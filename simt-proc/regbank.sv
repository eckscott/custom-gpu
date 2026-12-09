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
    (* ram_style = "block" *) logic [31:0] registers [0:127];

    // The lane initializes one address per clock through the normal write port.
    // Each warp's x0 reads zero. A matching write supplies the new operand.
    // Both operands hold between enabled reads.
    always_ff @(posedge clk) begin
        if (rd_en) begin
            rs1_data <= rs1_addr[4:0] == 0 ? 32'b0 : registers[rs1_addr];
            rs2_data <= rs2_addr[4:0] == 0 ? 32'b0 : registers[rs2_addr];
        end

        if (wr_en && wr_addr[4:0] != 0) begin
            registers[wr_addr] <= wr_data;
            if (rd_en && rs1_addr == wr_addr)
                rs1_data <= wr_data;
            if (rd_en && rs2_addr == wr_addr)
                rs2_data <= wr_data;
        end
    end
endmodule
