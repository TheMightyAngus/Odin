bits 64

extern _start_odin
extern _DYNAMIC:weak
extern __ehdr_start:weak
extern _odin_nocrt_tls_setup:weak
global _start

section .note.GNU-stack
section .text

;; Entry point for programs that specify -no-crt option
;; This entry point should be compatible with dynamic loaders on linux
;; The parameters the dynamic loader passes to the _start function:
;;    RDX = pointer to atexit function
;; The stack layout is as follows:
;;    +-------------------+
;;            NULL
;;    +-------------------+
;;           envp[m]
;;    +-------------------+
;;            ...
;;    +-------------------+
;;           envp[0]
;;    +-------------------+
;;            NULL
;;    +-------------------+
;;           argv[n]
;;    +-------------------+
;;            ...
;;    +-------------------+
;;           argv[0]
;;    +-------------------+
;;            argc
;;    +-------------------+ <------ RSP
;;
;;
;; A program linked as a static PIE (the compiler does this for -no-crt programs that link no shared library) has
;; no dynamic loader, so `_start` applies its relative relocations itself before any Odin code reads a pointer.
;; The kernel starts a process with RDX = 0; a dynamic loader passes its exit function there and has already
;; relocated the program. A program linked without PIE has no _DYNAMIC, and the weak reference reads zero.
;; The program's own ELF header is at link address 0, so the address of __ehdr_start is the load base.
_start:
    ;; Mark stack frame as the top of the stack
    xor rbp, rbp
    test rdx, rdx
    jnz .relocated
    lea r9, [rel _DYNAMIC]
    test r9, r9
    jz .relocated
    lea r8, [rel __ehdr_start]
    xor ecx, ecx            ; DT_RELA
    xor r10d, r10d          ; DT_RELASZ
    mov r11d, 24            ; DT_RELAENT
    xor esi, esi            ; DT_RELR
    xor edi, edi            ; DT_RELRSZ
.dyn_loop:
    mov rax, [r9]
    test rax, rax
    jz .dyn_done
    mov rdx, [r9 + 8]
    cmp rax, 7
    cmove rcx, rdx
    cmp rax, 8
    cmove r10, rdx
    cmp rax, 9
    cmove r11, rdx
    cmp rax, 36
    cmove rsi, rdx
    cmp rax, 35
    cmove rdi, rdx
    add r9, 16
    jmp .dyn_loop
.dyn_done:
    ;; RELA: only R_X86_64_RELATIVE (8) and R_X86_64_NONE (0) can occur without a loader.
    test rcx, rcx
    jz .relr
    add rcx, r8
    add r10, rcx
.rela_loop:
    cmp rcx, r10
    jae .relr
    mov eax, dword [rcx + 8]
    test eax, eax
    jz .rela_next
    cmp eax, 8
    jne .bad_relocation
    mov rax, [rcx + 16]
    add rax, r8
    mov rdx, [rcx]
    mov [r8 + rdx], rax
.rela_next:
    add rcx, r11
    jmp .rela_loop
.relr:
    ;; RELR (-z pack-relative-relocs): an even entry is an address to relocate and starts a run, an odd entry is a
    ;; bitmap of the 63 words after the run's current position.
    test rsi, rsi
    jz .relocated
    add rsi, r8
    add rdi, rsi
    xor r9d, r9d            ; current run position
.relr_loop:
    cmp rsi, rdi
    jae .relocated
    mov rax, [rsi]
    add rsi, 8
    test al, 1
    jnz .relr_bitmap
    lea r9, [r8 + rax]
    add [r9], r8
    add r9, 8
    jmp .relr_loop
.relr_bitmap:
    mov rdx, r9
    shr rax, 1              ; drop the marker bit; bit i now stands for the word at run position + i
.relr_bit:
    test rax, rax
    jz .relr_bitmap_done
    test al, 1
    jz .relr_bit_next
    add [rdx], r8
.relr_bit_next:
    add rdx, 8
    shr rax, 1
    jmp .relr_bit
.relr_bitmap_done:
    add r9, 63 * 8
    jmp .relr_loop
.bad_relocation:
    ;; A relocation that needs a symbol lookup cannot be applied without a loader.
    mov eax, 231            ; exit_group
    mov edi, 127
    syscall
    hlt
.relocated:
    ;; Linux -no-crt programs set up their thread-local storage (base/runtime/tls_nocrt_linux.odin) from the initial
    ;; stack before any Odin code runs; elsewhere the weak reference reads zero.
    lea rax, [rel _odin_nocrt_tls_setup]
    test rax, rax
    jz .tls_ready
    mov rbx, rsp
    mov rdi, rsp
    and rsp, -16
    call rax
    mov rsp, rbx
.tls_ready:
    ;; Load argc into 1st param reg, argv into 2nd param reg
    pop rdi
    mov rsi, rsp
    ;; Align stack pointer down to 16-bytes (sysv calling convention)
    and rsp, -16
    ;; Call into odin entry point
    call _start_odin
    jmp $$