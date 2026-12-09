################################################################################
# Filename: example_nexys4_top_sim.do
# Author: Ethan Scott, with OpenAI Codex
# Description: Load the original Nexys 4 DDR example and its lab waveform setup.
################################################################################
# Compilation and elaboration start a fresh simulation.
source compile_mig_sim.tcl
vlog example_nexys4_top.v
vlog example_nexys4_top_tb.v

vsim -t fs +notimingchecks -voptargs=+acc -L unisims_ver -L secureip \
    work.example_nexys4_top_tb work.glbl
do example_top_tb_wave.do
