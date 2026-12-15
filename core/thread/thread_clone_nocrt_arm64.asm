// Murk fork (SN03C1): clone(2) for core:thread in -no-crt Linux programs (no pthread_create).
//
// i64 _odin_nocrt_thread_clone(fn: proc "c" (rawptr), arg: rawptr, stack_top: rawptr, flags: u64, ptid: ^i32, ctid: ^i32, tls: uintptr)
//   x0 = fn, x1 = arg, x2 = stack_top, x3 = flags, x4 = ptid, x5 = ctid, x6 = tls (used with CLONE_SETTLS)
//
// The parent gets the new thread's id, or a negative errno. The child starts on stack_top, calls fn(arg) and leaves
// with exit(0), which ends only its own thread. arm64's clone order is (flags, stack, parent_tid, tls, child_tid).

.globl _odin_nocrt_thread_clone

.section .note.GNU-stack,"",%progbits
.section .text

_odin_nocrt_thread_clone:
    and  x2, x2, #-16
    stp  x0, x1, [x2, #-16]!
    mov  x0, x3
    mov  x1, x2
    mov  x2, x4
    mov  x3, x6
    mov  x4, x5
    mov  x8, #220           // SYS_clone
    svc  #0
    cbnz x0, 1f
    ldp  x9, x0, [sp], #16  // x9 = fn, x0 = arg
    mov  x29, xzr
    mov  x30, xzr
    blr  x9
    mov  x0, xzr
    mov  x8, #93            // SYS_exit: this thread only
    svc  #0
    brk  #0
1:
    ret
