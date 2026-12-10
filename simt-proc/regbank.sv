/***************************************************************************
 * Filename: regbank.sv
 * Author: Ethan Scott, with OpenAI Codex
 * Class: ECEN 520 / ECEN 528, Fall 2026
 * Description: Stores the four warp register contexts for one execution lane.
 * Each seven-bit address selects a warp and one of its 32 registers.
 ***************************************************************************/
`timescale 1ns/100ps

module regbank (
    input  logic        clk,
    input  logic        rd_en, wr_en,
    input  logic [6:0]  rs1_addr, rs2_addr, wr_addr,
    input  logic [31:0] wr_data,
    output logic [31:0] rs1_data, rs2_data
);

    (* ram_style = "block" *)
    logic [31:0] registers_a [0:127];

    (* ram_style = "block" *)
    logic [31:0] registers_b [0:127];

    logic [31:0] ram_rs1, ram_rs2;
    logic        valid_write;

    assign valid_write = wr_en && wr_addr[4:0] != 0;

    // BRAM A
    always_ff @(posedge clk) begin
        if (valid_write)
            registers_a[wr_addr] <= wr_data;

        if (rd_en)
            ram_rs1 <= registers_a[rs1_addr];
    end

    // BRAM B
    always_ff @(posedge clk) begin
        if (valid_write)
            registers_b[wr_addr] <= wr_data;

        if (rd_en)
            ram_rs2 <= registers_b[rs2_addr];
    end

    // Registered forwarding and x0 control
    logic        rs1_zero, rs2_zero;
    logic        rs1_forward, rs2_forward;
    logic [31:0] forward_data;

    always_ff @(posedge clk) begin
        if (rd_en) begin
            rs1_zero <= rs1_addr[4:0] == 0;
            rs2_zero <= rs2_addr[4:0] == 0;

            rs1_forward <= valid_write &&
                           rs1_addr == wr_addr;

            rs2_forward <= valid_write &&
                           rs2_addr == wr_addr;

            forward_data <= wr_data;
        end
    end

    // Operand selection outside BRAM
    assign rs1_data = rs1_zero    ? 32'b0 :
                      rs1_forward ? forward_data :
                                    ram_rs1;

    assign rs2_data = rs2_zero    ? 32'b0 :
                      rs2_forward ? forward_data :
                                    ram_rs2;

endmodule