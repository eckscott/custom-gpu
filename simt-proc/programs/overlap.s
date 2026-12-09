###############################################################################
# Filename: overlap.s
# Author: Ethan Scott (project), OpenAI Codex (implementation)
# Class: ECEN 528 / ECEN 520, Fall 2026
# Description: Leave one warp running three independent producers followed
# by consumers. Verify overlap and RAW interlocks without other ready warps.
# Functions: none.
###############################################################################
.text
	sltiu x1, x31, 4
	beq x1, x0, done
	addi x3, x31, 3
	addi x4, x31, 4
	addi x5, x31, 5
	add x6, x4, x5
	add x7, x3, x6
	andi x8, x31, 1
	bne x8, x0, join
	slli x9, x31, 2
	sw x7, 0(x9)
join:
	addi x31, x7, 1
	slli x10, x31, 2
done:
	ebreak
