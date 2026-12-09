/***************************************************************************
 * Filename: riscv_basic_pipeline.sv
 * Author: Ethan Scott, with OpenAI Codex
 * Class: ECEN 423 / ECEN 528, Fall 2026
 * Description: One physical EX/MEM/WB lane executes decoded instructions
 * using its own register bank for the four resident warp contexts.
 ***************************************************************************/
`timescale 1ns/100ps

module riscv_basic_pipeline #(
    parameter logic [31:0] IMEM_WORDS = 12,
    parameter logic [31:0] DATA_BYTES = 32'h0800_0000
) (
    input  logic clk, rst,
    // The shared ID stage broadcasts the selected instruction on issue.
    input  logic issue_fire,
    input  logic [6:0] rs1_addr, rs2_addr,
    input  logic [31:0] issue_pc, issue_imm,
    input  logic [3:0] issue_alu_op,
    input  logic [2:0] issue_branch_kind,
    input  logic issue_uses_rs1, issue_use_pc, issue_use_imm,
    input  logic issue_unsigned_compare, issue_is_jal, issue_is_jalr,
    output logic [31:0] resolve_pc,
    output logic invalid_target, invalid_address,
    // All four lanes advance together under the top's MEM and WB enables.
    input  logic normal_mem_enable, normal_wb_enable, memory_start,
    output logic [31:0] pending_address, pending_store_data,
    input  logic load_word_enable,
    input  logic [31:0] response_data,
    input  logic load_wb_valid, bank_write, init_done,
    input  logic [6:0] write_addr,
    input  logic [1:0] lane_id
);
    logic [31:0] ex_read1, ex_read2, ex_pc, ex_imm;
    logic [3:0] ex_alu_op;
    logic [2:0] ex_branch_kind;
    logic ex_uses_rs1, ex_use_pc, ex_use_imm, ex_unsigned_compare;
    logic ex_is_jal, ex_is_jalr;
    logic [31:0] op1, op2, compare_bias, alu_result, pc_plus_four;
    logic zero, branch_taken;
    logic [31:0] mem_result, wb_result, load_data, write_data;

    //////////////////////////////////////////////////////////////////////
    // EX operands, ALU and control targets
    //////////////////////////////////////////////////////////////////////

    // The lane reads both EX operands on issue and shares one write port with WB.
    regbank register_bank (
        .clk(clk), .rd_en(issue_fire), .wr_en(bank_write),
        .rs1_addr(rs1_addr), .rs2_addr(rs2_addr),
        .wr_addr(write_addr), .wr_data(write_data),
        .rs1_data(ex_read1), .rs2_data(ex_read2)
    );

    // Capture the decoded operation on the same edge as its register operands.
    always_ff @(posedge clk) begin
        if (rst) begin
            ex_pc <= '0;
            ex_imm <= '0;
            ex_alu_op <= '0;
            ex_branch_kind <= '0;
            ex_uses_rs1 <= '0;
            ex_use_pc <= '0;
            ex_use_imm <= '0;
            ex_unsigned_compare <= '0;
            ex_is_jal <= '0;
            ex_is_jalr <= '0;
        end else if (issue_fire) begin
            ex_pc <= issue_pc;
            ex_imm <= issue_imm;
            ex_alu_op <= issue_alu_op;
            ex_branch_kind <= issue_branch_kind;
            ex_uses_rs1 <= issue_uses_rs1;
            ex_use_pc <= issue_use_pc;
            ex_use_imm <= issue_use_imm;
            ex_unsigned_compare <= issue_unsigned_compare;
            ex_is_jal <= issue_is_jal;
            ex_is_jalr <= issue_is_jalr;
        end
    end

    assign op1 = ex_use_pc ? ex_pc : (ex_uses_rs1 ? ex_read1 : '0);
    assign op2 = ex_use_imm ? ex_imm : ex_read2;
    assign compare_bias = {ex_unsigned_compare, 31'b0};

    // The Lab 2 ALU compares signed values. Flipping both sign bits implements SLTU.
    alu lane_alu (
        .op1(op1 ^ compare_bias), .op2(op2 ^ compare_bias), .alu_op(ex_alu_op),
        .zero(zero), .result(alu_result)
    );

    assign pc_plus_four = ex_pc + 32'd4;
    assign branch_taken = (ex_branch_kind[2] ? alu_result[0] : zero) ^ ex_branch_kind[0];

    // EX resolves a branch using this lane's comparison, or JALR using its own rs1.
    always_comb begin
        resolve_pc = pc_plus_four;
        if (ex_is_jalr)
            resolve_pc = alu_result & 32'hffff_fffe;
        else if (ex_is_jal || branch_taken)
            resolve_pc = ex_pc + ex_imm;
    end

    assign invalid_target = (|resolve_pc[1:0]) || (resolve_pc >> 2) >= IMEM_WORDS;
    assign invalid_address = (|alu_result[1:0]) || alu_result >= DATA_BYTES;

    //////////////////////////////////////////////////////////////////////
    // MEM pass-through and this lane's pending DDR word
    //////////////////////////////////////////////////////////////////////

    // An ALU or link result can pass through MEM while DDR services an older group.
    always_ff @(posedge clk) begin
        if (rst)
            mem_result <= '0;
        else if (normal_mem_enable)
            mem_result <= (ex_is_jal || ex_is_jalr) ? pc_plus_four : alu_result;
    end

    // Hold the effective address and original rs2 until the shared controller is done.
    always_ff @(posedge clk) begin
        if (rst) begin
            pending_address <= '0;
            pending_store_data <= '0;
        end else if (memory_start) begin
            pending_address <= alu_result;
            pending_store_data <= ex_read2;
        end
    end

    // Only the lane selected for this DDR response captures the returned load word.
    always_ff @(posedge clk) begin
        if (rst)
            load_data <= '0;
        else if (load_word_enable)
            load_data <= response_data;
    end

    //////////////////////////////////////////////////////////////////////
    // WB to this lane's register bank
    //////////////////////////////////////////////////////////////////////

    // Keep the normal WB result when a completed load wins the shared write port.
    always_ff @(posedge clk) begin
        if (rst)
            wb_result <= '0;
        else if (normal_wb_enable)
            wb_result <= mem_result;
    end

    // Initialization uses the same port. Each x31 row starts with {warp, lane}.
    always_comb begin
        write_data = load_wb_valid ? load_data : wb_result;
        if (!init_done) begin
            write_data = '0;
            if (write_addr[4:0] == 5'd31)
                write_data = {28'b0, write_addr[6:5], lane_id};
        end
    end
endmodule
