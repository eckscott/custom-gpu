########################################################################
# Filename: vector_add.s
# Author: Ethan Scott (design), OpenAI Codex (implementation)
# Class: ECEN 520 / ECEN 528, Fall 2026
# Description: Each thread initializes A and B in DDR, then loads and adds
# its own pair and stores the sum in C. Execution begins at byte PC zero.
# Functions: none.
########################################################################

.eqv A_BASE 0x100
.eqv B_BASE 0x200
.eqv C_BASE 0x300

.text
	slli x1, x31, 2
	addi x2, x1, A_BASE
	addi x3, x1, B_BASE
	addi x4, x1, C_BASE
	slli x5, x31, 1
	sw x31, 0(x2)
	sw x5, 0(x3)
	lw x6, 0(x2)
	lw x7, 0(x3)
	add x8, x6, x7
	sw x8, 0(x4)
	ebreak
