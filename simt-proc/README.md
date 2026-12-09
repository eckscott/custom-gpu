# Four-warp SIMT processor

Four physical lanes serve four resident warps. Each thread starts at PC zero with its global thread ID in x31. Each clock, the scheduler can issue one buffered instruction from one warp to the lanes whose PCs match. An older warp can occupy MEM or WB while a new warp enters EX.

| Source | Responsibility |
| --- | --- |
| [project_top.sv](project_top.sv) | One IF, one decoder, four warp buffers, thread PCs, scoreboards and round-robin issue. Instantiates four lanes and carries their shared warp ID, mask and destination through the stages. Owns the DDR word sequencer, writeback grant and board I/O. |
| [riscv_basic_pipeline.sv](riscv_basic_pipeline.sv) | One EX/MEM/WB lane. Contains a 128-word register bank, one Lab 2 ALU, branch and address logic, MEM and WB result registers, and storage for its pending DDR word. |

For example, when warp 2 issues with mask `0101`, lanes 0 and 2 execute for threads 8 and 10. The issue edge captures the decoded controls and reads each bank at `{warp_id, rs}`. At WB the saved warp ID selects the destination row and the saved mask enables the writes to banks 0 and 2. [Lab 2 ALU](../lab02/alu.sv) · [Lab 3 register file](../lab03/regfile.sv)

A load or store reserves DDR at issue. The shared controller visits active lanes in ascending order, one word at a time. Independent arithmetic can still enter EX, including arithmetic from the warp that owns the reservation. A completed load gets the next WB grant and an overlapping ALU result holds for its turn.

## Board build

Put Vivado 2024.1's `vivado` on `PATH`. The default ECEN 520 checkout is `../../../Ecen520/520-eckscott` relative to this directory. Set `ECEN520_DIR` to the checkout containing `ddr/Makefile` and `tx_sim/tx.sv` if it is elsewhere. Supply your assembled `programs/vector_add.mem`, then run this command from `simt-proc/`.

```sh
make gen_bit
```

1. `make make_ip` delegates to the class `ddr/Makefile` target `make_ip`. In `ddr/ip`, the class rule creates `mig_7series_0/`, copies in `mig_a.prj` and `mig_7series_0.xci`, and runs `vivado -mode batch -source make_ip.tcl`.
2. `make make_example` delegates to the class `make_example` target. Its Tcl opens `managed_ip_project/managed_ip_project.xpr` and creates `example_design/mig_7series_0_ex/imports/`. The SIMT build reuses these projects when present. The class rules own the generated files in the ECEN 520 checkout.
3. `make gen_bit` orders both steps and builds `project_top`. The DDR import block in the SIMT synthesis script is copied from `ddr/synth_ddr_top.tcl`. It reads the controller RTL, the five example traffic-generator files and the generated MIG constraints in the class order. Synthesis runs back in `simt-proc/` so the ROM image resolves there. The bitstream, `project.log` and implementation reports are written there as well. [Makefile](Makefile) · [Synthesis Tcl](board/gen_bit.tcl)

The class export sets `sim.central_dir` to `/auto/fsg/eckscott/520-eckscott/ddr/ip/ip_user_files`. That path is specific to the class machine. The synthesis inputs are relative to the class `ddr/` directory.

The board clock is 100 MHz. The MMCM supplies the MIG with 200 MHz, and the processor and UART run on its 75 MHz user clock. Each 32-bit access selects one of four words in a 128-bit AXI beat. Writes use four byte strobes and complete on the AXI write response.

The FPGA transmits on D4 (`uart_tx`). The board schematic calls this signal `UART_RXD_OUT` because it feeds the USB bridge's receiver. C4 (`UART_TXD_IN`) is the input from the host. Its constraint and the other unused board pins are commented out in the full lab pin template. [Board constraints](board/project.xdc)

## Vector-add demo

The default program has 12 instructions and computes `C[i] = 3*i` for all sixteen threads. The byte bases of A, B and C are 0x100, 0x200 and 0x300. The ROM expects one 32-bit hexadecimal instruction per line, starting at byte PC zero. For simulation with another image, set the top's `IMAGE` and `IMEM_WORDS` parameters together. Generated images are local files. You can assemble them yourself or explicitly run `make programs` to use the repository's RARS JAR. [Demo assembly](programs/vector_add.s)

Open the serial port at **115200 baud, 8E1** and reset the board. After kernel drain, the top reads one C word from DDR and holds it through four UART byte transfers, least significant byte first. The frame contains 64 bytes in thread-ID order. LED0 indicates DDR calibration, LED1 kernel drain, LED2 completion of the final UART stop bit, and LED3 a fault.
