# Complete RV32G smoke program. Store results in RAM at 0x1000.
.section .start,"ax"
.globl _start
_start:
    lui t0, 1
    li a0, 6
    li a1, 7
    mul a2, a0, a1
    sw a2, 0(t0)
    amoadd.w.aqrl a3, a0, (t0)
    lr.w a4, (t0)
    addi a4, a4, 1
    sc.w a5, a4, (t0)
    lw a6, 0(t0)
    fcvt.d.w f0, a0
    fcvt.d.w f1, a1
    fmadd.d f2, f0, f1, f1
    fsqrt.d f3, f2
    fsd f3, 8(t0)
    fld f4, 8(t0)
    fcvt.s.d f5, f4
    fmul.s f6, f5, f5
    fsw f6, 16(t0)
    flw f7, 16(t0)
    fcvt.w.s a7, f7, rtz
    frflags t1
    fence.i
    ebreak
