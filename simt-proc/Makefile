################################################################################
# Filename: Makefile
# Author: Ethan Scott, with OpenAI Codex
# Class: ECEN 520 / ECEN 528, Fall 2026
# Description: Assemble SIMT programs and build the Nexys 4 DDR design.
################################################################################

gen_bit: project.bit

project.bit: check_image make_example
	vivado -mode batch -source board/gen_bit.tcl -log project.log -nojournal -notrace

sim_simt: check_image make_example
	vsim -c -modelsimini ../ip/modelsim.ini -l sim_simt.log \
	    -do "do sim_simt.do; run -all; quit"

check_image:
	test -s programs/vector_add.mem

################################
# DDR IP and example design
################################

MIG = ../ip/mig_7series_0/mig_7series_0/user_design
MIG_RTL = $(MIG)/rtl/mig_7series_0.v $(MIG)/rtl/mig_7series_0_mig.v \
          $(MIG)/rtl/mig_7series_0_mig_sim.v
MIG_XDC = $(MIG)/constraints/mig_7series_0.xdc
MIG_PROJECT = ../ip/managed_ip_project/managed_ip_project.xpr
IMPORTS = ../ip/example_design/mig_7series_0_ex/imports

make_ip: $(MIG_PROJECT)

$(MIG_PROJECT): ../ip/mig_a.prj ../ip/mig_7series_0.xci ../ip/make_ip.tcl $(MIG_RTL) $(MIG_XDC)
	mkdir -p ../ip/mig_7series_0
	cp ../ip/mig_a.prj ../ip/mig_7series_0.xci ../ip/mig_7series_0/
	cd ../ip && vivado -mode batch -source make_ip.tcl
	test -s $(MIG_PROJECT)
	touch -c $(MIG_PROJECT)

make_example: $(IMPORTS)/example_top.v

$(IMPORTS)/example_top.v: $(MIG_PROJECT) ../ip/create_example_project.tcl $(IMPORTS)/ddr2_model.v
	cd ../ip && vivado -mode batch -source create_example_project.tcl -nojournal -notrace
	test -s $(IMPORTS)/example_top.v
	touch -c $(IMPORTS)/example_top.v

# Vivado generates these files alongside the project and example top.
# A missing file causes Make to rerun the corresponding Vivado recipe.
$(MIG_RTL) $(MIG_XDC) $(IMPORTS)/ddr2_model.v:

make_example_bit: ../ip/example_nexys4_top.bit

../ip/example_nexys4_top.bit: $(IMPORTS)/example_top.v \
                             ../ip/example_nexys4_top.v ../ip/example_nexys4_top.xdc \
                             ../ip/example_nexys4_top_synth.tcl
	mkdir -p ../ip/logs
	cd ../ip && vivado -mode batch -source example_nexys4_top_synth.tcl \
	    -log ./logs/ddr_top_implement.log -nojournal -notrace

################################
# Program assembly
################################

programs: programs/vector_add.mem programs/collision.mem programs/control.mem \
          programs/divergence.mem programs/hazards.mem programs/overlap.mem

programs/vector_add.mem: programs/vector_add.s ../resources/rars1_6.jar
	java -jar ../resources/rars1_6.jar programs/vector_add.s mc CompactTextAtZero ae1 \
	    a dump .text HexText programs/vector_add.mem

programs/collision.mem: programs/collision.s ../resources/rars1_6.jar
	java -jar ../resources/rars1_6.jar programs/collision.s mc CompactTextAtZero ae1 \
	    a dump .text HexText programs/collision.mem

programs/control.mem: programs/control.s ../resources/rars1_6.jar
	java -jar ../resources/rars1_6.jar programs/control.s mc CompactTextAtZero ae1 \
	    a dump .text HexText programs/control.mem

programs/divergence.mem: programs/divergence.s ../resources/rars1_6.jar
	java -jar ../resources/rars1_6.jar programs/divergence.s mc CompactTextAtZero ae1 \
	    a dump .text HexText programs/divergence.mem

programs/hazards.mem: programs/hazards.s ../resources/rars1_6.jar
	java -jar ../resources/rars1_6.jar programs/hazards.s mc CompactTextAtZero ae1 \
	    a dump .text HexText programs/hazards.mem

programs/overlap.mem: programs/overlap.s ../resources/rars1_6.jar
	java -jar ../resources/rars1_6.jar programs/overlap.s mc CompactTextAtZero ae1 \
	    a dump .text HexText programs/overlap.mem

################################
# Clean
################################

clean_ip:
	rm -rf ../ip/mig_7series_0 ../ip/managed_ip_project ../ip/ip_user_files

clean_example:
	rm -rf ../ip/example_design ../ip/logs
	rm -f ../ip/example_nexys4_top.bit ../ip/example_nexys4_top.dcp ../ip/example_nexys4_top_*.rpt

clean: clean_ip clean_example
	rm -rf work .Xil xsim.dir .wsdata
	rm -f *.mti *.mpf *.wlf transcript questa.ini *.log *.dcp *clockInfo.txt \
	    *.bit *.rpt *.jou *.bak .nfs* *.mem *.str tight_setup_hold_pins.txt *.pb *.wdb
	cd ../ip && rm -rf work .Xil xsim.dir .wsdata
	cd ../ip && rm -f *.mti *.mpf *.wlf transcript questa.ini *.log *.dcp *clockInfo.txt \
	    *.bit *.rpt *.jou *.bak .nfs* *.mem *.str tight_setup_hold_pins.txt *.pb *.wdb
