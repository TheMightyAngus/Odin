.extern _start_odin

.globl _start

.section .text
_start:
    mov x29, xzr
    ldr x0, [sp]
    add x1, sp, #8
    // AND cannot read sp, so align through x2 (Murk fork: this line did not assemble).
    mov x2, sp
    and x2, x2, #-16
    mov sp, x2
    bl _start_odin
    brk #0