###############################################################################
# Filename: control.s
# Author: Ethan Scott (project), OpenAI Codex (implementation)
# Class: ECEN 528 / ECEN 520, Fall 2026
# Description: Exercise divergent indirect jumps, link dependencies, a finite
# loop and early lane exit. Each thread owns its output word.
# Functions: none.
###############################################################################
.text
	andi x1, x31, 3
	slli x2, x1, 2
	auipc x3, 0
	addi x3, x3, 17
	add x3, x3, x2
	jalr x4, 0(x3)
	# The lanes enter four distinct instructions and reconverge at the last.
	addi x5, x5, 1
	addi x5, x5, 2
	addi x5, x5, 4
	addi x5, x5, 8
	add x5, x5, x4
	addi x6, x1, 1
loop:
	addi x6, x6, -1
	bne x6, x0, loop
	andi x7, x31, 1
	bne x7, x0, join
	addi x5, x5, 64
join:
	slli x8, x31, 2
	sw x5, 0(x8)
	beq x7, x0, even_exit
	ebreak
even_exit:
	jal x9, link_test
	ebreak
link_test:
	sw x9, 64(x8)
	ebreak
