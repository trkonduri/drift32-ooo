	.text
	.attribute	4, 16
	.attribute	5, "rv32i2p1"
	.file	"example.c"
	.globl	plus7                           # -- Begin function plus7
	.p2align	2
	.type	plus7,@function
plus7:                                  # @plus7
# %bb.0:
	addi	a0, a0, 7
	ret
.Lfunc_end0:
	.size	plus7, .Lfunc_end0-plus7
                                        # -- End function
	.globl	times5                          # -- Begin function times5
	.p2align	2
	.type	times5,@function
times5:                                 # @times5
# %bb.0:
	slli	a1, a0, 2
	add	a0, a1, a0
	ret
.Lfunc_end1:
	.size	times5, .Lfunc_end1-times5
                                        # -- End function
	.globl	play                            # -- Begin function play
	.p2align	2
	.type	play,@function
play:                                   # @play
# %bb.0:
	addi	sp, sp, -16
	sw	ra, 12(sp)                      # 4-byte Folded Spill
	sw	s0, 8(sp)                       # 4-byte Folded Spill
	li	a0, 35
	call	plus7
	lui	s0, 1
	sw	a0, 0(s0)
	li	a0, 9
	call	times5
	sw	a0, 4(s0)
	lw	ra, 12(sp)                      # 4-byte Folded Reload
	lw	s0, 8(sp)                       # 4-byte Folded Reload
	addi	sp, sp, 16
	ret
.Lfunc_end2:
	.size	play, .Lfunc_end2-play
                                        # -- End function
	.ident	"clang version 18.1.6 (https://github.com/ziglang/zig-bootstrap 98bc6bf4fc4009888d33941daf6b600d20a42a56)"
	.section	".note.GNU-stack","",@progbits
	.addrsig
