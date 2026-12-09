################################################################################
# Filename: compile_mig_sim.tcl
# Author: Ethan Scott, with OpenAI Codex
# Description: Compile the lab MIG simulation sources for the example and GPU.
################################################################################
set ip_dir [file dirname [file normalize [info script]]]
set rtl [file join $ip_dir mig_7series_0 mig_7series_0 user_design rtl]
set example [file join $ip_dir example_design mig_7series_0_ex]
set imports [file join $example imports]
set rtl_dirs {clocking controller ecc ip_top phy ui axi}

if {![file isdirectory work]} {
    vlib work
}

# Compile the simulation version of the controller and its referenced RTL.
set incdirs [list +incdir+$rtl +incdir+$imports]
foreach dir $rtl_dirs {
    lappend incdirs +incdir+$rtl/$dir
}
vlog -incr {*}$incdirs $rtl/mig_7series_0.v $rtl/mig_7series_0_mig_sim.v
foreach dir $rtl_dirs {
    vlog -incr {*}$incdirs {*}[glob -directory $rtl/$dir *.v]
}

# Compile the traffic generator and the 1 Gbit x16 DDR2 model from the example.
vlog -incr {*}$incdirs {*}[glob -directory $imports mig_7series_v4_2_*.v]
vlog -incr +incdir+$imports +define+x1Gb +define+sg25E +define+x16 $imports/ddr2_model.v
vlog -incr $imports/wiredly.v
set sim_scripts [file join $example mig_7series_0_ex.ip_user_files sim_scripts]
set glbl [file join $sim_scripts mig_7series_0 questa glbl.v]
if {![file isfile $glbl]} {
    set glbl [file join $env(XILINX_VIVADO) data verilog src glbl.v]
}
vlog -incr $glbl
