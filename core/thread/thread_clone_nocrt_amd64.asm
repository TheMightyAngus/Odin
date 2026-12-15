bits 64

; Murk fork (SN03C1): clone(2) for core:thread in -no-crt Linux programs (no pthread_create).
;
; i64 _odin_nocrt_thread_clone(fn: proc "c" (rawptr), arg: rawptr, stack_top: rawptr, flags: u64, ptid: ^i32, ctid: ^i32)
;   rdi = fn, rsi = arg, rdx = stack_top, rcx = flags, r8 = ptid, r9 = ctid
;
; The parent gets the new thread's id, or a negative errno. The child starts on stack_top with nothing of the
; parent's frame, so fn and arg travel on the new stack; the child calls fn(arg) and leaves with exit(0), which ends
; only its own thread.

global _odin_nocrt_thread_clone

section .note.GNU-stack
section .text

_odin_nocrt_thread_clone:
    and  rdx, -16
    sub  rdx, 16
    mov  [rdx], rdi         ; fn
    mov  [rdx + 8], rsi     ; arg
    mov  rdi, rcx           ; flags
    mov  rsi, rdx           ; child stack
    mov  rdx, r8            ; parent_tid
    mov  r10, r9            ; child_tid
    xor  r8d, r8d           ; tls (none: -no-crt builds are -no-thread-local)
    mov  eax, 56            ; SYS_clone
    syscall
    test rax, rax
    jnz  .parent
    xor  ebp, ebp           ; the child's outermost frame
    pop  rax                ; fn
    pop  rdi                ; arg; rsp is 16-byte aligned again for the call
    call rax
    xor  edi, edi
    mov  eax, 60            ; SYS_exit: this thread only
    syscall
    ud2
.parent:
    ret
