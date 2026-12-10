/***************************************************************************
 * Filename: project_top.sv
 * Author: Ethan Scott, with OpenAI Codex
 * Class: ECEN 520 / ECEN 528, Fall 2026
 * Description: Fetches and decodes one instruction stream for four resident
 * warps on the Nexys 4 DDR. Issues one masked group to four execution lanes,
 * arbitrates DDR2 and writeback, and sends the results through the class UART.
 ***************************************************************************/
`timescale 1ns/100ps
`include "riscv_alu_constants.sv"
`include "riscv_datapath_constants.sv"

module project_top #(
    parameter IMAGE = "programs/vector_add.mem",
    parameter logic [31:0] IMEM_WORDS = 12
) (
    input  logic clk_100mhz, cpu_reset_n,
    output logic uart_tx,
    output logic [3:0] led,
    inout  logic [15:0] ddr2_dq,
    inout  logic [1:0] ddr2_dqs_n, ddr2_dqs_p,
    output logic [12:0] ddr2_addr,
    output logic [2:0] ddr2_ba,
    output logic ddr2_ras_n, ddr2_cas_n, ddr2_we_n,
    output logic [0:0] ddr2_ck_p, ddr2_ck_n, ddr2_cke, ddr2_cs_n, ddr2_odt,
    output logic [1:0] ddr2_dm
);
    localparam logic [2:0] SLTU = 3'b011, BLTU = 3'b110, BGEU = 3'b111;
    localparam logic [6:0] OPCODE_AUIPC = 7'h17, OPCODE_SYSTEM = 7'h73;
    localparam logic [6:0] FUNCT7_ALTERNATE = 7'h20;
    localparam logic [31:0] EBREAK_WORD = 32'h0010_0073;
    localparam ROM_ADDR_WIDTH = IMEM_WORDS > 1 ? $clog2(IMEM_WORDS) : 1;
    localparam logic [31:0] C_BASE = 32'h0000_0300;
    localparam logic [6:0] FRAME_BYTES = 7'd64;
    localparam UI_CLK_HZ = 75_000_000;
    localparam BAUD_RATE = 115_200;
    localparam NUM_WARPS = 4;
    localparam NUM_LANES = 4;
    localparam logic [NUM_LANES-1:0][1:0] LANE_IDS = {2'd3, 2'd2, 2'd1, 2'd0};

    typedef enum logic [2:0] {
        MEM_IDLE, CHECK_ADDRESSES, SEND_WORD, WAIT_WORD, LOAD_WB
    } mem_state_t;
    typedef enum logic [2:0] {
        AXI_IDLE, AXI_WRITE, AXI_WRITE_ACK, AXI_READ, AXI_READ_ACK,
        AXI_RESPONSE, AXI_ERROR
    } axi_state_t;

    (* ASYNC_REG = "TRUE" *) logic [1:0] reset_100;
    (* ASYNC_REG = "TRUE" *) logic [3:0] reset_200;
    logic clk_200_src, clk_200, clk_feedback, locked, clk, rst, calibrated;
    logic init_done, launch, launched, run_enable, kernel_done, done;
    logic core_fault, fault, ex_ready, pipeline_empty, mem_busy;
    logic issue_waits_for_check, check_targets, target_fault, address_fault;
    logic [1:0] mem_owner;
    logic [1:0] issue_warp, wb_warp;
    logic issue_fire, resolve_valid, wb_valid;
    logic [31:0] issue_pc;
    logic [3:0] issue_mask, wb_mask;
    logic [3:0][31:0] resolve_pc;
    logic [4:0] wb_rd;

    logic [NUM_LANES-1:0][31:0] thread_pc [0:NUM_WARPS-1];
    logic [3:0][3:0] live, control_pending, eligible_lanes, group_mask, group_mask_q;
    logic [3:0] group_valid_q, warp_issued, warp_resolved;
    logic [3:0][3:0] issued_lanes, resolved_lanes, check_target_lanes;
    logic [3:0] bad_target_warp;
    logic [3:0][1:0] pair_valid;
    logic [3:0][1:0][31:0] pair_pc;
    logic [3:0][31:0] candidate_pc, candidate_pc_q;
    logic [3:0] buffer_valid, next_buffer_valid, current_entry, ready_warps;
    logic [3:0] illegal, data_blocked;

    // Each warp bank holds one 32-bit register scoreboard per lane.
    logic [NUM_LANES-1:0][31:0] busy [0:NUM_WARPS-1];
    logic [NUM_WARPS-1:0][31:0] warp_set_mask, warp_clear_mask;
    logic [NUM_WARPS-1:0] bank_empty;

    // Each decoded buffer belongs to one warp and loads with its returning ROM word.
    logic [3:0][31:0] buffer_pc, buffer_next_pc, buffer_imm;
    logic [3:0][4:0] buffer_rs1, buffer_rs2, buffer_rd;
    logic [3:0][3:0] buffer_alu_op;
    logic [3:0][2:0] buffer_branch_kind;
    logic [3:0] buffer_legal, buffer_uses_rs1, buffer_uses_rs2, buffer_writes_rd;
    logic [3:0] buffer_use_pc, buffer_use_imm, buffer_unsigned_compare;
    logic [3:0] buffer_is_control, buffer_is_jal, buffer_is_jalr;
    logic [3:0] buffer_is_store, buffer_is_mem_instr, buffer_is_ebreak;

    // Instruction fields and control signals from the shared ID stage.
    logic [6:0] id_opcode, id_funct7;
    logic [2:0] id_funct3, id_branch_kind;
    logic [4:0] id_rs1, id_rs2, id_rd;
    logic [31:0] id_imm, id_imm_i, id_imm_s, id_imm_b, id_imm_u, id_imm_j;
    logic [3:0] id_alu_op;
    logic id_legal, id_uses_rs1, id_uses_rs2, id_writes_rd;
    logic id_use_pc, id_use_imm, id_unsigned_compare;
    logic id_is_control, id_is_jal, id_is_jalr;
    logic id_is_store, id_is_mem_instr, id_is_ebreak;
    logic issue_is_control, issue_writes_rd, issue_is_mem_instr;
    logic [4:0] issue_rd;

    (* rom_style = "block" *) logic [31:0] instruction_memory [0:IMEM_WORDS-1];
    logic [31:0] fetched_word, fetch_pc;
    logic [1:0] issue_rr, fetch_rr, fetch_warp;
    logic [3:0] fetchable;
    logic fetch_fire, fetch_pending, fill_matches;
    logic [1:0] fetch_tag_warp;
    logic [31:0] fetch_tag_pc;

    // One tag per pipeline stage identifies the warp and lanes owning its results.
    logic ex_valid, ex_is_control, ex_is_store, ex_is_mem_instr, ex_writes_rd;
    logic mem_valid, normal_wb_valid, ex_fire, mem_ready, wb_ready;
    logic normal_mem_enable, normal_wb_enable, normal_grant;
    logic [1:0] ex_warp, mem_warp, normal_wb_warp;
    logic [3:0] ex_mask, mem_mask, normal_wb_mask;
    logic [4:0] ex_rd, mem_rd, normal_wb_rd;
    logic [3:0] bad_pending_address, bank_write, load_word_enable;
    logic [6:0] init_addr, rs1_addr, rs2_addr, write_addr;

    // Only one load/store group owns DDR. Each lane holds its own address and data.
    mem_state_t mem_state, next_mem_state;
    logic memory_start, pending_store, rsp_fire, load_wb_valid;
    logic [1:0] pending_warp, current_lane;
    logic [4:0] pending_rd;
    logic [3:0] pending_mask, remaining, current_lane_mask, after_response;
    logic [3:0][31:0] pending_address, pending_store_data;

    logic core_req, core_req_ready, core_write, core_rsp, core_rsp_ready;
    logic [31:0] core_addr, core_data;
    axi_state_t axi_state, next_axi_state;
    logic req_valid, req_write, rsp_ready;
    logic [31:0] req_addr, response_data;
    logic [26:2] word_address;
    logic [31:0] store_data;
    logic sent_address, sent_data;
    logic [26:0] beat_addr;
    logic [15:0] wstrb;
    logic [127:0] rdata;
    logic awvalid, awready, wvalid, wready, bvalid, arready, rvalid, rlast;
    logic [1:0] bresp, rresp;
    logic tx_send, tx_busy;
    logic [6:0] bytes_sent;
    logic [7:0] tx_byte;

    //////////////////////////////////////////////////////////////////////
    // Kernel launch and completion on the MIG user clock
    //////////////////////////////////////////////////////////////////////

    assign launch = init_done && calibrated && !launched;
    assign fault = core_fault || axi_state == AXI_ERROR;
    assign run_enable = launched && !kernel_done && !fault;
    assign led = {fault, done, kernel_done, calibrated};

    // Initialize the same register row in all four lane banks on each clock.
    always_ff @(posedge clk) begin
        if (rst)
            init_addr <= '0;
        else if (!init_done)
            init_addr <= init_addr + 1'b1;
    end

    // Launch is eligible after the final warp's x31 row has been written.
    always_ff @(posedge clk) begin
        if (rst)
            init_done <= 1'b0;
        else if (&init_addr)
            init_done <= 1'b1;
    end

    // Start the sixteen contexts after register initialization and DDR calibration.
    always_ff @(posedge clk) begin
        if (rst)
            launched <= 1'b0;
        else if (launch)
            launched <= 1'b1;
    end

    // Stop issue until reset on an illegal instruction, PC or data address.
    always_ff @(posedge clk) begin
        if (rst)
            core_fault <= 1'b0;
        else if (run_enable && ((|illegal) || target_fault || address_fault))
            core_fault <= 1'b1;
    end

    // Give readback the DDR port only after all accepted effects have drained.
    always_ff @(posedge clk) begin
        if (rst)
            kernel_done <= 1'b0;
        else if (run_enable && live == '0 && control_pending == '0 && (&bank_empty) &&
                 buffer_valid == '0 && !fetch_pending && pipeline_empty)
            kernel_done <= 1'b1;
    end

    //////////////////////////////////////////////////////////////////////
    // IF: Instruction fetch
    //////////////////////////////////////////////////////////////////////

    assign eligible_lanes = live & ~control_pending;

    // Compare lanes 0/1 and 2/3 in parallel, then compare the valid pair winners.
    always_comb begin
        candidate_pc = '1;
        group_mask = '0;
        for (logic [31:0] warp = 0; warp < NUM_WARPS; warp = warp + 1) begin
            pair_valid[warp][0] = |eligible_lanes[warp][1:0];
            pair_valid[warp][1] = |eligible_lanes[warp][3:2];
            pair_pc[warp][0] = thread_pc[warp][1];
            pair_pc[warp][1] = thread_pc[warp][3];
            if (eligible_lanes[warp][0] && (!eligible_lanes[warp][1] ||
                thread_pc[warp][0] < thread_pc[warp][1]))
                pair_pc[warp][0] = thread_pc[warp][0];
            if (eligible_lanes[warp][2] && (!eligible_lanes[warp][3] ||
                thread_pc[warp][2] < thread_pc[warp][3]))
                pair_pc[warp][1] = thread_pc[warp][2];

            if (pair_valid[warp][0] && (!pair_valid[warp][1] ||
                pair_pc[warp][0] < pair_pc[warp][1]))
                candidate_pc[warp] = pair_pc[warp][0];
            else if (pair_valid[warp][1])
                candidate_pc[warp] = pair_pc[warp][1];

            for (logic [31:0] lane = 0; lane < NUM_LANES; lane = lane + 1)
                group_mask[warp][lane] = eligible_lanes[warp][lane] &&
                                         thread_pc[warp][lane] == candidate_pc[warp];
        end
    end

    // Capture the group from registered thread state. A state-changing edge
    // invalidates that warp's snapshot until the updated state has been sampled.
    always_ff @(posedge clk) begin
        if (rst) begin
            candidate_pc_q <= '0;
            group_mask_q <= '0;
            group_valid_q <= '0;
        end else begin
            candidate_pc_q <= candidate_pc;
            group_mask_q <= group_mask;
            for (logic [31:0] warp = 0; warp < NUM_WARPS; warp = warp + 1)
                group_valid_q[warp] <= (|eligible_lanes[warp]) && !launch &&
                                       !warp_issued[warp] && !warp_resolved[warp] &&
                                       !bad_target_warp[warp];
        end
    end

    // Fetch only for an empty buffer with a current group and no outstanding tag.
    always_comb begin
        fetchable = '0;
        for (logic [31:0] warp = 0; warp < NUM_WARPS; warp = warp + 1)
            fetchable[warp] = !buffer_valid[warp] && group_valid_q[warp];
        if (fetch_pending)
            fetchable[fetch_tag_warp] = 1'b0;
    end

    // Start with the fetch pointer. The two-bit warp index wraps after warp 3.
    always_comb begin
        case (1'b1)
            fetchable[fetch_rr]:        fetch_warp = fetch_rr;
            fetchable[fetch_rr + 2'd1]: fetch_warp = fetch_rr + 2'd1;
            fetchable[fetch_rr + 2'd2]: fetch_warp = fetch_rr + 2'd2;
            fetchable[fetch_rr + 2'd3]: fetch_warp = fetch_rr + 2'd3;
            default:                    fetch_warp = fetch_rr;
        endcase
    end

    assign fetch_pc = candidate_pc_q[fetch_warp];
    assign fetch_fire = run_enable && !(|illegal) && (|fetchable);

    // Synthesis initializes the shared instruction ROM from the assembled words.
    initial $readmemh(IMAGE, instruction_memory);

    // The tag and ROM output load on the same edge. Fetch validity resets separately.
    always_ff @(posedge clk) begin
        if (fetch_fire)
            fetched_word <= instruction_memory[fetch_pc[ROM_ADDR_WIDTH+1:2]];
    end

    // A new request may enter on the same edge that the prior response fills ID.
    always_ff @(posedge clk) begin
        if (rst)
            fetch_pending <= 1'b0;
        else
            fetch_pending <= fetch_fire;
    end

    // Preserve the requesting warp and byte PC for the synchronous ROM response.
    always_ff @(posedge clk) begin
        if (rst) begin
            fetch_tag_warp <= '0;
            fetch_tag_pc <= '0;
        end else if (fetch_fire) begin
            fetch_tag_warp <= fetch_warp;
            fetch_tag_pc <= fetch_pc;
        end
    end

    // Fetch arbitration progresses independently of the issue pointer.
    always_ff @(posedge clk) begin
        if (rst)
            fetch_rr <= '0;
        else if (fetch_fire)
            fetch_rr <= fetch_warp + 2'd1;
    end

    //////////////////////////////////////////////////////////////////////
    // ID: Instruction decode and per-warp buffers
    //////////////////////////////////////////////////////////////////////

    assign id_opcode = fetched_word[OPCODE_MSB:OPCODE_LSB];
    assign id_funct3 = fetched_word[FUNCT3_MSB:FUNCT3_LSB];
    assign id_funct7 = fetched_word[FUNCT7_MSB:FUNCT7_LSB];
    assign id_rs1 = fetched_word[RS_1_MSB:RS_1_LSB];
    assign id_rs2 = fetched_word[RS_2_MSB:RS_2_LSB];
    assign id_rd = fetched_word[RD_MSB:RD_LSB];

    // Sign-extend each immediate in the same bit order as the scalar datapath.
    assign id_imm_i = {{IMM_I_SIGN_EXT_BITS{fetched_word[IMM_MSB]}},
                       fetched_word[IMM_MSB:IMM_I_LSB]};
    assign id_imm_s = {{IMM_S_SIGN_EXT_BITS{fetched_word[IMM_MSB]}},
                       fetched_word[IMM_MSB:IMM_S_LSB_1],
                       fetched_word[IMM_S_MSB_2:IMM_S_LSB_2]};
    assign id_imm_b = {{IMM_SB_SIGN_EXT_BITS{fetched_word[IMM_MSB]}},
                       fetched_word[IMM_MSB], fetched_word[IMM_SB_BIT_11],
                       fetched_word[IMM_SB_BIT_10:IMM_SB_BIT_5],
                       fetched_word[IMM_SB_BIT_4:IMM_SB_BIT_1], 1'b0};
    assign id_imm_u = {fetched_word[IMM_U_MSB:IMM_U_LSB], {IMM_U_0_PAD_BITS{1'b0}}};
    assign id_imm_j = {{IMM_UJ_SIGN_EXT_BITS{fetched_word[IMM_UJ_MSB]}},
                       fetched_word[IMM_UJ_BIT_19:IMM_UJ_BIT_12],
                       fetched_word[IMM_UJ_BIT_11],
                       fetched_word[IMM_UJ_BIT_10:IMM_UJ_BIT_1], 1'b0};

    // Decode the returning instruction once. Source-use bits qualify scoreboard reads.
    always_comb begin
        id_legal = 1'b0;
        id_uses_rs1 = 1'b0;
        id_uses_rs2 = 1'b0;
        id_writes_rd = 1'b0;
        id_use_pc = 1'b0;
        id_use_imm = 1'b0;
        id_unsigned_compare = 1'b0;
        id_branch_kind = '0;
        id_is_control = 1'b0;
        id_is_jal = 1'b0;
        id_is_jalr = 1'b0;
        id_is_store = 1'b0;
        id_is_mem_instr = 1'b0;
        id_is_ebreak = 1'b0;
        id_imm = id_imm_i;
        id_alu_op = ADD_OP;

        case (id_opcode)
            OPCODE_R_TYPE, OPCODE_I_TYPE: begin
                id_uses_rs1 = 1'b1;
                id_uses_rs2 = id_opcode == OPCODE_R_TYPE;
                id_writes_rd = 1'b1;
                id_use_imm = id_opcode == OPCODE_I_TYPE;
                id_legal = 1'b1;
                if (id_uses_rs2 || id_funct3 == SLL || id_funct3 == SRL)
                    id_legal = id_funct7 == FUNCT7_ADD ||
                               (id_funct7 == FUNCT7_ALTERNATE &&
                                (id_funct3 == SRL || (id_uses_rs2 && id_funct3 == ADD)));

                case (id_funct3)
                    ADD: if (id_uses_rs2 && id_funct7 == FUNCT7_ALTERNATE)
                        id_alu_op = SUB_OP;
                    SLL:  id_alu_op = SLL_OP;
                    SLT:  id_alu_op = SLT_OP;
                    SLTU: begin
                        id_alu_op = SLT_OP;
                        id_unsigned_compare = 1'b1;
                    end
                    XOR: id_alu_op = XOR_OP;
                    SRL: id_alu_op = id_funct7 == FUNCT7_SRL ? SRL_OP : SRA_OP;
                    OR:  id_alu_op = OR_OP;
                    AND: id_alu_op = AND_OP;
                    default: id_legal = 1'b0;
                endcase
            end
            OPCODE_U_TYPE, OPCODE_AUIPC: begin
                id_legal = 1'b1;
                id_writes_rd = 1'b1;
                id_use_pc = id_opcode == OPCODE_AUIPC;
                id_use_imm = 1'b1;
                id_imm = id_imm_u;
            end
            OPCODE_LW, OPCODE_SW: begin
                id_legal = id_funct3 == FUNCT3_LW;
                id_uses_rs1 = 1'b1;
                id_uses_rs2 = id_opcode == OPCODE_SW;
                id_writes_rd = id_opcode == OPCODE_LW;
                id_use_imm = 1'b1;
                id_is_store = id_opcode == OPCODE_SW;
                id_is_mem_instr = 1'b1;
                if (id_is_store)
                    id_imm = id_imm_s;
            end
            OPCODE_SB_TYPE: begin
                id_uses_rs1 = 1'b1;
                id_uses_rs2 = 1'b1;
                id_is_control = 1'b1;
                id_branch_kind = id_funct3;
                id_imm = id_imm_b;
                id_legal = 1'b1;
                case (id_funct3)
                    BEQ, BNE: id_alu_op = SUB_OP;
                    BLT, BGE: id_alu_op = SLT_OP;
                    BLTU, BGEU: begin
                        id_alu_op = SLT_OP;
                        id_unsigned_compare = 1'b1;
                    end
                    default: id_legal = 1'b0;
                endcase
            end
            OPCODE_JAL, OPCODE_JALR: begin
                id_is_jal = id_opcode == OPCODE_JAL;
                id_is_jalr = id_opcode == OPCODE_JALR;
                id_legal = id_is_jal || id_funct3 == 3'b000;
                id_writes_rd = 1'b1;
                id_is_control = 1'b1;
                id_uses_rs1 = id_is_jalr;
                id_use_imm = 1'b1;
                if (id_is_jal)
                    id_imm = id_imm_j;
            end
            OPCODE_SYSTEM: begin
                id_is_ebreak = fetched_word == EBREAK_WORD;
                id_legal = id_is_ebreak;
            end
            default: id_legal = 1'b0;
        endcase
    end

    assign fill_matches = fetch_pending && group_valid_q[fetch_tag_warp] &&
                          fetch_tag_pc == candidate_pc_q[fetch_tag_warp];

    // Load the returning PC and decoded controls into the same warp buffer.
    always_ff @(posedge clk) begin
        if (rst) begin
            buffer_pc <= '0;
            buffer_next_pc <= '0;
            buffer_legal <= '0;
            buffer_uses_rs1 <= '0;
            buffer_uses_rs2 <= '0;
            buffer_writes_rd <= '0;
            buffer_rs1 <= '0;
            buffer_rs2 <= '0;
            buffer_rd <= '0;
            buffer_imm <= '0;
            buffer_alu_op <= '0;
            buffer_use_pc <= '0;
            buffer_use_imm <= '0;
            buffer_unsigned_compare <= '0;
            buffer_branch_kind <= '0;
            buffer_is_control <= '0;
            buffer_is_jal <= '0;
            buffer_is_jalr <= '0;
            buffer_is_store <= '0;
            buffer_is_mem_instr <= '0;
            buffer_is_ebreak <= '0;
        end else if (fill_matches) begin
            buffer_pc[fetch_tag_warp] <= fetch_tag_pc;
            buffer_next_pc[fetch_tag_warp] <= fetch_tag_pc + 32'd4;
            buffer_legal[fetch_tag_warp] <= id_legal;
            buffer_uses_rs1[fetch_tag_warp] <= id_uses_rs1;
            buffer_uses_rs2[fetch_tag_warp] <= id_uses_rs2;
            buffer_writes_rd[fetch_tag_warp] <= id_writes_rd;
            buffer_rs1[fetch_tag_warp] <= id_rs1;
            buffer_rs2[fetch_tag_warp] <= id_rs2;
            buffer_rd[fetch_tag_warp] <= id_rd;
            buffer_imm[fetch_tag_warp] <= id_imm;
            buffer_alu_op[fetch_tag_warp] <= id_alu_op;
            buffer_use_pc[fetch_tag_warp] <= id_use_pc;
            buffer_use_imm[fetch_tag_warp] <= id_use_imm;
            buffer_unsigned_compare[fetch_tag_warp] <= id_unsigned_compare;
            buffer_branch_kind[fetch_tag_warp] <= id_branch_kind;
            buffer_is_control[fetch_tag_warp] <= id_is_control;
            buffer_is_jal[fetch_tag_warp] <= id_is_jal;
            buffer_is_jalr[fetch_tag_warp] <= id_is_jalr;
            buffer_is_store[fetch_tag_warp] <= id_is_store;
            buffer_is_mem_instr[fetch_tag_warp] <= id_is_mem_instr;
            buffer_is_ebreak[fetch_tag_warp] <= id_is_ebreak;
        end
    end

    // If a fill coincides with a change to its warp, group_valid_q drops on that
    // edge. The following cycle discards the buffered word before it can issue.
    always_comb begin
        next_buffer_valid = current_entry;
        if (issue_fire)
            next_buffer_valid[issue_warp] = 1'b0;
        if (fill_matches)
            next_buffer_valid[fetch_tag_warp] = 1'b1;
    end

    // A matching new fill takes priority over consuming the previous entry.
    always_ff @(posedge clk) begin
        if (rst)
            buffer_valid <= '0;
        else
            buffer_valid <= next_buffer_valid;
    end

    //////////////////////////////////////////////////////////////////////
    // Warp scheduling and register scoreboard
    //////////////////////////////////////////////////////////////////////

    // Check each registered bank for completion and its equal-PC group for hazards.
    always_comb begin
        data_blocked = '0;
        for (logic [31:0] warp = 0; warp < NUM_WARPS; warp = warp + 1) begin
            bank_empty[warp] = busy[warp] == '0;
            for (logic [31:0] lane = 0; lane < NUM_LANES; lane = lane + 1)
                if (group_mask_q[warp][lane] &&
                    ((buffer_uses_rs1[warp] && busy[warp][lane][buffer_rs1[warp]]) ||
                     (buffer_uses_rs2[warp] && busy[warp][lane][buffer_rs2[warp]]) ||
                     (buffer_writes_rd[warp] && busy[warp][lane][buffer_rd[warp]])))
                    data_blocked[warp] = 1'b1;
        end
    end

    // DDR blocks its owner and all other memory instructions until group completion.
    always_comb begin
        current_entry = '0;
        illegal = '0;
        ready_warps = '0;
        for (logic [31:0] warp = 0; warp < NUM_WARPS; warp = warp + 1) begin
            current_entry[warp] = buffer_valid[warp] && group_valid_q[warp] &&
                                  buffer_pc[warp] == candidate_pc_q[warp];
            illegal[warp] = group_valid_q[warp] && ((|candidate_pc_q[warp][1:0]) ||
                            (candidate_pc_q[warp] >> 2) >= IMEM_WORDS ||
                            (current_entry[warp] && !buffer_legal[warp]));
            ready_warps[warp] = current_entry[warp] && !illegal[warp] &&
                                !data_blocked[warp] &&
                                !(mem_busy && buffer_is_mem_instr[warp]) &&
                                !(mem_busy && mem_owner == warp[1:0]);
        end
    end

    // Start with the issue pointer. The two-bit warp index wraps after warp 3.
    always_comb begin
        case (1'b1)
            ready_warps[issue_rr]:        issue_warp = issue_rr;
            ready_warps[issue_rr + 2'd1]: issue_warp = issue_rr + 2'd1;
            ready_warps[issue_rr + 2'd2]: issue_warp = issue_rr + 2'd2;
            ready_warps[issue_rr + 2'd3]: issue_warp = issue_rr + 2'd3;
            default:                      issue_warp = issue_rr;
        endcase
    end

    assign issue_pc = buffer_pc[issue_warp];
    assign issue_mask = group_mask_q[issue_warp];
    assign issue_is_control = buffer_is_control[issue_warp];
    assign issue_is_mem_instr = buffer_is_mem_instr[issue_warp];
    assign issue_writes_rd = buffer_writes_rd[issue_warp];
    assign issue_rd = buffer_rd[issue_warp];

    // Issue changes thread state immediately. Hold younger groups until all lanes
    // of an older control or memory instruction have passed their registered check.
    assign issue_waits_for_check = (ex_valid && (ex_is_control || ex_is_mem_instr)) ||
                                  check_targets || mem_state == CHECK_ADDRESSES;
    assign issue_fire = run_enable && !(|illegal) && !issue_waits_for_check &&
                        ex_ready && (|ready_warps);

    // Move priority past the winner only when EX actually accepts its instruction.
    always_ff @(posedge clk) begin
        if (rst)
            issue_rr <= '0;
        else if (issue_fire)
            issue_rr <= issue_warp + 2'd1;
    end

    // Apply issue and resolution to the captured warp and lane masks.
    always_comb begin
        for (logic [31:0] warp = 0; warp < NUM_WARPS; warp = warp + 1) begin
            warp_issued[warp] = issue_fire && issue_warp == warp[1:0];
            warp_resolved[warp] = resolve_valid && ex_warp == warp[1:0];
            issued_lanes[warp] = warp_issued[warp] ? group_mask_q[warp] : '0;
            resolved_lanes[warp] = warp_resolved[warp] ? ex_mask : '0;
        end
    end

    // Each lane advances on ordinary issue. An EX redirect has write priority.
    always_ff @(posedge clk) begin
        if (rst) begin
            for (logic [31:0] warp = 0; warp < NUM_WARPS; warp = warp + 1)
                thread_pc[warp] <= '0;
        end else begin
            for (logic [31:0] warp = 0; warp < NUM_WARPS; warp = warp + 1)
                for (logic [31:0] lane = 0; lane < NUM_LANES; lane = lane + 1)
                    if (resolved_lanes[warp][lane])
                        thread_pc[warp][lane] <= resolve_pc[lane];
                    else if (issued_lanes[warp][lane] && !buffer_is_control[warp] &&
                             !buffer_is_ebreak[warp])
                        thread_pc[warp][lane] <= buffer_next_pc[warp];
        end
    end

    // EBREAK removes only the issuing lanes from future PC groups.
    always_ff @(posedge clk) begin
        if (rst)
            live <= '0;
        else if (launch)
            live <= '1;
        else
            for (logic [31:0] warp = 0; warp < NUM_WARPS; warp = warp + 1)
                if (warp_issued[warp] && buffer_is_ebreak[warp])
                    live[warp] <= live[warp] & ~issued_lanes[warp];
    end

    // Each warp marks its issued control lanes and clears its resolved lanes.
    always_ff @(posedge clk) begin
        if (rst)
            control_pending <= '0;
        else
            for (logic [31:0] warp = 0; warp < NUM_WARPS; warp = warp + 1)
                control_pending[warp] <= (control_pending[warp] & ~resolved_lanes[warp]) |
                    (buffer_is_control[warp] ? issued_lanes[warp] : '0);
    end

    // Mark the lanes whose resolved targets just entered their thread PC registers.
    always_ff @(posedge clk) begin
        if (rst) begin
            check_targets <= 1'b0;
            check_target_lanes <= '0;
        end else begin
            check_targets <= resolve_valid;
            check_target_lanes <= resolved_lanes;
        end
    end

    // Check every resolved target, including lanes outside the new minimum-PC group.
    always_comb begin
        bad_target_warp = '0;
        for (logic [31:0] warp = 0; warp < NUM_WARPS; warp = warp + 1)
            for (logic [31:0] lane = 0; lane < NUM_LANES; lane = lane + 1)
                if (check_target_lanes[warp][lane] && ((|thread_pc[warp][lane][1:0]) ||
                    (thread_pc[warp][lane] >> 2) >= IMEM_WORDS))
                    bad_target_warp[warp] = 1'b1;
    end

    assign target_fault = |bad_target_warp;

    // Decode issue and writeback destinations for each warp independently.
    always_comb begin
        warp_set_mask = '0;
        warp_clear_mask = '0;
        for (logic [31:0] warp = 0; warp < NUM_WARPS; warp = warp + 1) begin
            if (issue_fire && issue_writes_rd && issue_rd != 0 &&
                issue_warp == warp[1:0])
                warp_set_mask[warp] = 32'b1 << issue_rd;
            if (wb_valid && wb_warp == warp[1:0])
                warp_clear_mask[warp] = 32'b1 << wb_rd;
        end
    end

    // Each lane clears completed writes and gives a new reservation priority.
    always_ff @(posedge clk) begin
        if (rst) begin
            for (logic [31:0] warp = 0; warp < NUM_WARPS; warp = warp + 1)
                busy[warp] <= '0;
        end else begin
            for (logic [31:0] warp = 0; warp < NUM_WARPS; warp = warp + 1)
                for (logic [31:0] lane = 0; lane < NUM_LANES; lane = lane + 1)
                    busy[warp][lane] <= (busy[warp][lane] &
                        ~(wb_mask[lane] ? warp_clear_mask[warp] : '0)) |
                        (issue_mask[lane] ? warp_set_mask[warp] : '0);
        end
    end

    //////////////////////////////////////////////////////////////////////
    // Four execution lanes and their shared stage control
    //////////////////////////////////////////////////////////////////////

    assign rs1_addr = {issue_warp, buffer_rs1[issue_warp]};
    assign rs2_addr = {issue_warp, buffer_rs2[issue_warp]};
    assign write_addr = init_done ? {wb_warp, wb_rd} : init_addr;
    assign bank_write = init_done ? (wb_mask & {NUM_LANES{wb_valid}}) : '1;

    // Each instance is one thread position. Common ports broadcast the decoded
    // instruction. Lane IDs, enables and return data connect by instance index.
    riscv_basic_pipeline #(.IMEM_WORDS(IMEM_WORDS)) lanes [NUM_LANES-1:0] (
        .clk(clk), .rst(rst), .issue_fire(issue_fire),
        .rs1_addr(rs1_addr), .rs2_addr(rs2_addr),
        .issue_pc(issue_pc), .issue_imm(buffer_imm[issue_warp]),
        .issue_alu_op(buffer_alu_op[issue_warp]),
        .issue_branch_kind(buffer_branch_kind[issue_warp]),
        .issue_uses_rs1(buffer_uses_rs1[issue_warp]),
        .issue_use_pc(buffer_use_pc[issue_warp]),
        .issue_use_imm(buffer_use_imm[issue_warp]),
        .issue_unsigned_compare(buffer_unsigned_compare[issue_warp]),
        .issue_is_jal(buffer_is_jal[issue_warp]),
        .issue_is_jalr(buffer_is_jalr[issue_warp]),
        .resolve_pc(resolve_pc), .invalid_target(), .invalid_address(),
        .normal_mem_enable(normal_mem_enable),
        .normal_wb_enable(normal_wb_enable), .memory_start(memory_start),
        .pending_address(pending_address), .pending_store_data(pending_store_data),
        .load_word_enable(load_word_enable), .response_data(response_data),
        .load_wb_valid(load_wb_valid), .bank_write(bank_write), .init_done(init_done),
        .write_addr(write_addr), .lane_id(LANE_IDS)
    );

    // Keep the group tag aligned with the operands captured by each lane on issue.
    always_ff @(posedge clk) begin
        if (rst) begin
            ex_valid <= 1'b0;
            ex_warp <= '0;
            ex_mask <= '0;
            ex_rd <= '0;
            ex_writes_rd <= 1'b0;
            ex_is_control <= 1'b0;
            ex_is_mem_instr <= 1'b0;
            ex_is_store <= 1'b0;
        end else if (ex_ready) begin
            ex_valid <= issue_fire;
            ex_warp <= issue_warp;
            ex_mask <= issue_mask;
            ex_rd <= issue_rd;
            ex_writes_rd <= issue_writes_rd;
            ex_is_control <= issue_is_control;
            ex_is_mem_instr <= issue_is_mem_instr;
            ex_is_store <= buffer_is_store[issue_warp];
        end
    end

    assign ex_fire = ex_valid && !fault &&
                     (ex_is_mem_instr ? mem_state == MEM_IDLE : mem_ready);
    assign ex_ready = !ex_valid || ex_fire;
    assign resolve_valid = ex_fire && ex_is_control;
    assign normal_mem_enable = ex_fire && !ex_is_mem_instr && ex_writes_rd && ex_rd != 0;
    assign mem_ready = !mem_valid || wb_ready;

    // Advance the tag for a normal result in step with the lanes' MEM registers.
    always_ff @(posedge clk) begin
        if (rst) begin
            mem_valid <= 1'b0;
            mem_warp <= '0;
            mem_mask <= '0;
            mem_rd <= '0;
        end else if (target_fault) begin
            // Discard the failed control's link even if WB is backpressured.
            mem_valid <= 1'b0;
        end else if (mem_ready) begin
            mem_valid <= normal_mem_enable;
            mem_warp <= ex_warp;
            mem_mask <= ex_mask;
            mem_rd <= ex_rd;
        end
    end

    assign load_wb_valid = mem_state == LOAD_WB;
    assign normal_grant = normal_wb_valid && !load_wb_valid;
    assign wb_ready = !normal_wb_valid || normal_grant;
    assign normal_wb_enable = mem_valid && wb_ready;

    // A completed load wins WB. Hold the normal tag and all four results together.
    always_ff @(posedge clk) begin
        if (rst) begin
            normal_wb_valid <= 1'b0;
            normal_wb_warp <= '0;
            normal_wb_mask <= '0;
            normal_wb_rd <= '0;
        end else if (wb_ready) begin
            // Only a validated link may claim the architectural write port.
            normal_wb_valid <= mem_valid && !target_fault;
            normal_wb_warp <= mem_warp;
            normal_wb_mask <= mem_mask;
            normal_wb_rd <= mem_rd;
        end
    end

    assign wb_valid = (axi_state != AXI_ERROR) &&
                      (load_wb_valid ? pending_rd != 0 : normal_grant);
    assign wb_warp = load_wb_valid ? pending_warp : normal_wb_warp;
    assign wb_mask = load_wb_valid ? pending_mask : normal_wb_mask;
    assign wb_rd = load_wb_valid ? pending_rd : normal_wb_rd;
    assign pipeline_empty = !ex_valid && !mem_valid && !normal_wb_valid &&
                            !mem_busy && mem_state == MEM_IDLE;

    //////////////////////////////////////////////////////////////////////
    // One outstanding memory instruction shared by the four lanes
    //////////////////////////////////////////////////////////////////////

    assign memory_start = ex_fire && ex_is_mem_instr;

    // Check alignment and the 27-bit DDR byte address range for the entire group.
    always_comb begin
        for (logic [31:0] lane = 0; lane < NUM_LANES; lane = lane + 1)
            bad_pending_address[lane] = pending_mask[lane] &&
                ((|pending_address[lane][1:0]) || (|pending_address[lane][31:27]));
    end

    assign address_fault = mem_state == CHECK_ADDRESSES && (|bad_pending_address);

    // Capture the reservation owner before EX hands the group to the memory FSM.
    always_ff @(posedge clk) begin
        if (rst)
            mem_owner <= '0;
        else if (issue_fire && issue_is_mem_instr)
            mem_owner <= issue_warp;
    end

    // Reserve on issue, through the last store response or the masked load WB.
    always_ff @(posedge clk) begin
        if (rst)
            mem_busy <= 1'b0;
        else if (issue_fire && issue_is_mem_instr)
            mem_busy <= 1'b1;
        else if (load_wb_valid || (rsp_fire && pending_store && after_response == 0))
            mem_busy <= 1'b0;
    end

    // Save the issuing tag while the lanes capture their addresses and store data.
    always_ff @(posedge clk) begin
        if (rst) begin
            pending_store <= 1'b0;
            pending_warp <= '0;
            pending_mask <= '0;
            pending_rd <= '0;
        end else if (memory_start) begin
            pending_store <= ex_is_store;
            pending_warp <= ex_warp;
            pending_mask <= ex_mask;
            pending_rd <= ex_rd;
        end
    end

    // Select the lowest remaining active lane. The request stays stable until its reply.
    always_comb begin
        current_lane = 2'd3;
        if (remaining[0])
            current_lane = 2'd0;
        else if (remaining[1])
            current_lane = 2'd1;
        else if (remaining[2])
            current_lane = 2'd2;
    end

    assign core_req = mem_state == SEND_WORD;
    assign core_write = pending_store;
    assign core_addr = pending_address[current_lane];
    assign core_data = pending_store_data[current_lane];
    assign core_rsp_ready = mem_state == WAIT_WORD;
    assign rsp_fire = core_rsp && core_rsp_ready;
    assign current_lane_mask = 4'b0001 << current_lane;
    assign after_response = remaining & ~current_lane_mask;
    assign load_word_enable = (rsp_fire && !pending_store) ? current_lane_mask : '0;

    // Accept one word request and its response before selecting the next lane.
    always_comb begin
        next_mem_state = mem_state;
        case (mem_state)
            MEM_IDLE: if (memory_start) next_mem_state = CHECK_ADDRESSES;
            CHECK_ADDRESSES: if (!(|bad_pending_address)) next_mem_state = SEND_WORD;
            SEND_WORD: if (core_req_ready) next_mem_state = WAIT_WORD;
            WAIT_WORD: if (core_rsp) begin
                if (|after_response)
                    next_mem_state = SEND_WORD;
                else if (pending_store)
                    next_mem_state = MEM_IDLE;
                else
                    next_mem_state = LOAD_WB;
            end
            LOAD_WB: next_mem_state = MEM_IDLE;
            default: next_mem_state = MEM_IDLE;
        endcase
    end

    // Track the current word transfer and the final load grant.
    always_ff @(posedge clk) begin
        if (rst)
            mem_state <= MEM_IDLE;
        else
            mem_state <= next_mem_state;
    end

    // Completion removes one lane. The original mask is retained for writeback.
    always_ff @(posedge clk) begin
        if (rst)
            remaining <= '0;
        else if (memory_start)
            remaining <= ex_mask;
        else if (rsp_fire)
            remaining <= after_response;
    end

    //////////////////////////////////////////////////////////////////////
    // DDR word port and UART readback
    //////////////////////////////////////////////////////////////////////

    assign core_req_ready = !kernel_done && axi_state == AXI_IDLE;
    assign core_rsp = !kernel_done && axi_state == AXI_RESPONSE;
    assign req_valid = kernel_done ? (bytes_sent < FRAME_BYTES && !fault) : core_req;
    assign req_write = !kernel_done && core_write;
    assign req_addr = kernel_done ? C_BASE + {25'b0, bytes_sent[6:2], 2'b00} : core_addr;
    assign rsp_ready = kernel_done ? (tx_send && (&bytes_sent[1:0])) : core_rsp_ready;

    // Use one aligned 16-byte AXI beat. Address bits [3:2] select its word.
    assign beat_addr = {word_address[26:4], 4'b0};
    assign wstrb = 16'h000f << {word_address[3:2], 2'b00};
    assign awvalid = axi_state == AXI_WRITE && !sent_address;
    assign wvalid = axi_state == AXI_WRITE && !sent_data;

    // The MIG accepts AW and W independently. Complete the word on B or RLAST.
    always_comb begin
        next_axi_state = axi_state;
        case (axi_state)
            AXI_IDLE: if (req_valid) begin
                if ((|req_addr[31:27]) || (|req_addr[1:0]))
                    next_axi_state = AXI_ERROR;
                else if (req_write)
                    next_axi_state = AXI_WRITE;
                else
                    next_axi_state = AXI_READ;
            end
            AXI_WRITE: if ((sent_address || awready) && (sent_data || wready))
                next_axi_state = AXI_WRITE_ACK;
            AXI_WRITE_ACK: if (bvalid)
                next_axi_state = bresp == 0 ? AXI_RESPONSE : AXI_ERROR;
            AXI_READ: if (arready)
                next_axi_state = AXI_READ_ACK;
            AXI_READ_ACK: if (rvalid)
                next_axi_state = rlast && rresp == 0 ? AXI_RESPONSE : AXI_ERROR;
            AXI_RESPONSE: if (rsp_ready)
                next_axi_state = AXI_IDLE;
            default: next_axi_state = AXI_ERROR;
        endcase
    end

    // A failed AXI access stops further requests until board reset.
    always_ff @(posedge clk) begin
        if (rst)
            axi_state <= AXI_IDLE;
        else
            axi_state <= next_axi_state;
    end

    // Keep the word address stable across the command, data and response phases.
    always_ff @(posedge clk) begin
        if (rst)
            word_address <= '0;
        else if (axi_state == AXI_IDLE && req_valid)
            word_address <= req_addr[26:2];
    end

    // Hold a store's payload even when the address channel finishes first.
    always_ff @(posedge clk) begin
        if (rst)
            store_data <= '0;
        else if (axi_state == AXI_IDLE && req_valid && req_write)
            store_data <= core_data;
    end

    // Suppress a second write address while waiting for the data handshake.
    always_ff @(posedge clk) begin
        if (rst)
            sent_address <= 1'b0;
        else if (axi_state == AXI_IDLE)
            sent_address <= 1'b0;
        else if (awvalid && awready)
            sent_address <= 1'b1;
    end

    // Suppress a second write beat while waiting for the address handshake.
    always_ff @(posedge clk) begin
        if (rst)
            sent_data <= 1'b0;
        else if (axi_state == AXI_IDLE)
            sent_data <= 1'b0;
        else if (wvalid && wready)
            sent_data <= 1'b1;
    end

    // The same register holds a load for WB or a readback word for four UART starts.
    always_ff @(posedge clk) begin
        if (rst)
            response_data <= '0;
        else if (axi_state == AXI_READ_ACK && rvalid)
            response_data <= rdata[word_address[3:2] * 32 +: 32];
    end

    assign tx_send = kernel_done && axi_state == AXI_RESPONSE && !tx_busy && !fault;
    assign tx_byte = response_data[bytes_sent[1:0] * 8 +: 8];

    // Low bits select the byte. Accepting byte three releases the word response.
    always_ff @(posedge clk) begin
        if (rst)
            bytes_sent <= '0;
        else if (tx_send)
            bytes_sent <= bytes_sent + 1'b1;
    end

    // Transmit 115200 baud, 8E1 on D4 (UART_RXD_OUT to the USB bridge).
    tx #(.CLK_FREQUENCY(UI_CLK_HZ), .BAUD_RATE(BAUD_RATE), .PARITY(1'b0)) transmitter (
        .clk(clk), .rst(rst), .send(tx_send), .din(tx_byte),
        .busy(tx_busy), .tx_out(uart_tx)
    );

    // Wait for the transmitter to finish the final stop bit before lighting LED2.
    always_ff @(posedge clk) begin
        if (rst)
            done <= 1'b0;
        else
            done <= bytes_sent == FRAME_BYTES && !tx_busy && !fault;
    end

    //////////////////////////////////////////////////////////////////////
    // Nexys 4 DDR clocking and memory controller
    //////////////////////////////////////////////////////////////////////

    // Assert board reset asynchronously and release it on the oscillator clock.
    always_ff @(posedge clk_100mhz or negedge cpu_reset_n) begin
        if (!cpu_reset_n)
            reset_100 <= '1;
        else
            reset_100 <= {reset_100[0], 1'b0};
    end

    // Multiply the 100 MHz input to a 1 GHz VCO and divide by five for the MIG.
    MMCME2_BASE #(
        .CLKIN1_PERIOD(10.0), .CLKFBOUT_MULT_F(10.0), .DIVCLK_DIVIDE(1),
        .CLKOUT0_DIVIDE_F(5.0)
    ) board_mmcm (
        .CLKIN1(clk_100mhz), .RST(reset_100[1]), .PWRDWN(1'b0), .LOCKED(locked),
        .CLKFBIN(clk_feedback), .CLKFBOUT(clk_feedback), .CLKOUT0(clk_200_src)
    );

    // Distribute the 200 MHz reference on the global clock network.
    BUFG clock_buffer (.I(clk_200_src), .O(clk_200));

    // Release the active-low MIG system reset four reference edges after lock.
    always_ff @(posedge clk_200 or negedge locked) begin
        if (!locked)
            reset_200 <= '1;
        else
            reset_200 <= {reset_200[2:0], 1'b0};
    end

    // The MIG drives the 75 MHz user clock and supplies all DDR2 pin constraints.
    mig_7series_0 u_mig_7series_0 (
        .ddr2_dq(ddr2_dq), .ddr2_dqs_n(ddr2_dqs_n), .ddr2_dqs_p(ddr2_dqs_p),
        .ddr2_addr(ddr2_addr), .ddr2_ba(ddr2_ba),
        .ddr2_ras_n(ddr2_ras_n), .ddr2_cas_n(ddr2_cas_n), .ddr2_we_n(ddr2_we_n),
        .ddr2_ck_p(ddr2_ck_p), .ddr2_ck_n(ddr2_ck_n), .ddr2_cke(ddr2_cke),
        .ddr2_cs_n(ddr2_cs_n), .ddr2_dm(ddr2_dm), .ddr2_odt(ddr2_odt),
        .sys_clk_i(clk_200), .sys_rst(!reset_200[3]), .aresetn(locked),
        .ui_clk(clk), .ui_clk_sync_rst(rst), .init_calib_complete(calibrated),
        .mmcm_locked(),
        .app_sr_req(1'b0), .app_ref_req(1'b0), .app_zq_req(1'b0),
        .app_sr_active(), .app_ref_ack(), .app_zq_ack(),
        .s_axi_awid(4'd0), .s_axi_awaddr(beat_addr), .s_axi_awlen(8'd0),
        .s_axi_awsize(3'd4), .s_axi_awburst(2'b01), .s_axi_awlock(1'b0),
        .s_axi_awcache(4'b0011), .s_axi_awprot(3'b0), .s_axi_awqos(4'b0),
        .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        .s_axi_wdata({4{store_data}}), .s_axi_wstrb(wstrb), .s_axi_wlast(1'b1),
        .s_axi_wvalid(wvalid), .s_axi_wready(wready), .s_axi_bid(),
        .s_axi_bresp(bresp), .s_axi_bvalid(bvalid),
        .s_axi_bready(axi_state == AXI_WRITE_ACK),
        .s_axi_arid(4'd0), .s_axi_araddr(beat_addr), .s_axi_arlen(8'd0),
        .s_axi_arsize(3'd4), .s_axi_arburst(2'b01), .s_axi_arlock(1'b0),
        .s_axi_arcache(4'b0011), .s_axi_arprot(3'b0), .s_axi_arqos(4'b0),
        .s_axi_arvalid(axi_state == AXI_READ), .s_axi_arready(arready),
        .s_axi_rid(), .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rlast(rlast),
        .s_axi_rvalid(rvalid), .s_axi_rready(axi_state == AXI_READ_ACK)
    );
endmodule
