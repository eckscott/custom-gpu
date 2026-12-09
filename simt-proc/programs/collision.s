###############################################################################
# Filename: collision.s
# Author: Ethan Scott (project), OpenAI Codex (implementation)
# Class: ECEN 528 / ECEN 520, Fall 2026
# Description: Warp zero loads while the other three warps generate independent
# writes. Loop lengths keep ALU results flowing through the load grant cycle.
# Functions: none.
###############################################################################
.text
	sltiu x1, x31, 4
	beq x1, x0, arithmetic
	lw x2, 0(x0)
	addi x3, x31, 1
	add x4, x2, x3
	ebreak
arithmetic:
	addi x5, x0, 24
loop:
	addi x6, x31, 1
	addi x7, x31, 2
	addi x8, x31, 3
	addi x9, x31, 4
	addi x5, x5, -1
	bne x5, x0, loop
	ebreak
