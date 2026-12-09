################################################################################
# Filename: sim_simt.do
# Author: Ethan Scott, with OpenAI Codex
# Description: Load the SIMT board and DDR2 model for Questa batch simulation.
################################################################################
onerror {quit -force -code 1}

# Elaboration starts a fresh simulation. The testbench supplies clock and reset.
source ../ip/compile_mig_sim.tcl
vlog -sv +incdir+../include ../lab02/alu.sv
vlog -sv regbank.sv riscv_basic_pipeline.sv tx.sv
vlog -sv +incdir+../include project_top.sv
vlog -sv simt_tb.sv

vsim -t fs +notimingchecks -voptargs=+acc -L unisims_ver -L secureip \
    work.simt_tb work.glbl
