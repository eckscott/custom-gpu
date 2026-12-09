###############################################################################
# Filename: divergence.s
# Author: Ethan Scott (project), OpenAI Codex (implementation)
# Class: ECEN 528 / ECEN 520, Fall 2026
# Description: Odd lanes branch over one instruction at byte PC 0x100.
# Functions: none.
###############################################################################
# Expand 61 padding words so the tested branch is exactly at PC 0x100.
.macro pad2
	nop
	nop
.end_macro
.macro pad4
	pad2
	pad2
.end_macro
.macro pad8
	pad4
	pad4
.end_macro
.macro pad16
	pad8
	pad8
.end_macro
.macro pad32
	pad16
	pad16
.end_macro

.text
	andi x1, x31, 1
	addi x2, x0, 1
	jal x0, split
	pad32
	pad16
	pad8
	pad4
	nop
split:
	beq x1, x2, join
	addi x3, x31, -1
join:
	addi x4, x3, 2
	ebreak
