// Murk fork (SN03C1): clone(2) for core:thread in -no-crt Linux programs (no pthread_create).
//
// i64 _odin_nocrt_thread_clone(fn: proc "c" (rawptr), arg: rawptr, stack_top: rawptr, flags: u64, ptid: ^i32, ctid: ^i32, tls: uintptr)
//   a0 = fn, a1 = arg, a2 = stack_top, a3 = flags, a4 = ptid, a5 = ctid, a6 = tls (used with CLONE_SETTLS)
//
// The parent gets the new thread's id, or a negative errno. The child starts on stack_top, calls fn(arg) and leaves
// with exit(0), which ends only its own thread. riscv64's clone order is (flags, stack, parent_tid, tls, child_tid).

.globl _odin_nocrt_thread_clone

.section .note.GNU-stack,"",%progbits
.section .text

_odin_nocrt_thread_clone:
    andi a2, a2, -16
    addi a2, a2, -16
    sd   a0, 0(a2)
    sd   a1, 8(a2)
    mv   a0, a3
    mv   a1, a2
    mv   a2, a4
    mv   a3, a6
    mv   a4, a5
    li   a7, 220            // SYS_clone
    ecall
    bnez a0, 1f
    ld   t0, 0(sp)          // t0 = fn
    ld   a0, 8(sp)          // a0 = arg
    addi sp, sp, 16
    li   ra, 0
    li   s0, 0
    jalr t0
    li   a0, 0
    li   a7, 93             // SYS_exit: this thread only
    ecall
    ebreak
1:
    ret
