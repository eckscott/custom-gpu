/***************************************************************************
 * Filename: simt_tb.sv
 * Author: Ethan Scott, with OpenAI Codex
 * Class: ECEN 520 / ECEN 528, Fall 2026
 * Description: Connects the SIMT board to the lab's x16 DDR2 memory model,
 * applies board reset and runs until UART readback completes or a fault occurs.
 ***************************************************************************/
`timescale 1ns/1ps

// The bidirectional pins are resolved nets shared by the FPGA and the DDR2 chip.
module simt_tb (
    inout logic [15:0] ddr2_dq,
    inout logic [1:0] ddr2_dqs_p, ddr2_dqs_n, ddr2_dm
);
    logic clk_100mhz, cpu_reset_n, uart_tx;
    logic [3:0] led;
    logic [12:0] ddr2_addr;
    logic [2:0] ddr2_ba;
    logic ddr2_ck_p, ddr2_ck_n, ddr2_cke, ddr2_cs_n, ddr2_odt;
    logic ddr2_ras_n, ddr2_cas_n, ddr2_we_n;

    // Drive the same oscillator period and reset pulse as the Nexys 4 DDR example.
    initial begin
        clk_100mhz = 1'b0;
        forever #5 clk_100mhz = ~clk_100mhz;
    end

    initial begin
        cpu_reset_n = 1'b0;
        #200 cpu_reset_n = 1'b1;
        wait (led[2] || led[3]);
        if (led[3])
            $fatal(1, "SIMT fault before UART completion");
        $finish;
    end

    // The 64-byte frame takes about 6.1 ms on the wire, after DDR calibration.
    initial begin
        #20ms;
        $fatal(1, "SIMT board simulation timed out (LEDs %b)", led);
    end

    // Exercise the same clock, controller and UART path used by the board build.
    project_top dut (
        .clk_100mhz(clk_100mhz), .cpu_reset_n(cpu_reset_n), .uart_tx(uart_tx),
        .led(led), .ddr2_dq(ddr2_dq), .ddr2_dqs_p(ddr2_dqs_p),
        .ddr2_dqs_n(ddr2_dqs_n), .ddr2_addr(ddr2_addr), .ddr2_ba(ddr2_ba),
        .ddr2_ras_n(ddr2_ras_n), .ddr2_cas_n(ddr2_cas_n), .ddr2_we_n(ddr2_we_n),
        .ddr2_ck_p(ddr2_ck_p), .ddr2_ck_n(ddr2_ck_n), .ddr2_cke(ddr2_cke),
        .ddr2_cs_n(ddr2_cs_n), .ddr2_dm(ddr2_dm), .ddr2_odt(ddr2_odt)
    );

    // Attach the single x16 component at the FPGA pins with zero board delay.
    ddr2_model memory (
        .ck(ddr2_ck_p), .ck_n(ddr2_ck_n), .cke(ddr2_cke), .cs_n(ddr2_cs_n),
        .ras_n(ddr2_ras_n), .cas_n(ddr2_cas_n), .we_n(ddr2_we_n),
        .dm_rdqs(ddr2_dm), .ba(ddr2_ba), .addr(ddr2_addr), .dq(ddr2_dq),
        .dqs(ddr2_dqs_p), .dqs_n(ddr2_dqs_n), .rdqs_n(), .odt(ddr2_odt)
    );
endmodule
