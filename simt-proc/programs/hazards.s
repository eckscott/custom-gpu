###############################################################################
# Filename: hazards.s
# Author: Ethan Scott (project), OpenAI Codex (implementation)
# Class: ECEN 528 / ECEN 520, Fall 2026
# Description: Overlap a load with independent ALU writes and force both
# destination and source hazards. Exercise delayed store-data capture.
# Functions: none.
###############################################################################
.text
	slli x1, x31, 2
	addi x3, x31, 100
	sw x3, 0(x1)
	addi x3, x3, -17
	lw x5, 0(x1)
	addi x6, x0, 7
	add x7, x6, x6
	addi x5, x31, 67
	sw x5, 64(x1)
	lw x8, 0(x1)
	add x9, x7, x8
	sw x9, 128(x1)
	lw x0, 0(x1)
	addi x0, x31, 11
	ebreak
