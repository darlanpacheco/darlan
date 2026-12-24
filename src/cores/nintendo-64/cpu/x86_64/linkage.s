.intel_syntax noprefix
.text

.macro vector register
.globl dynarec_jump_vaddr_\register
.hidden dynarec_jump_vaddr_\register
dynarec_jump_vaddr_\register:
    mov edi, \register
    jmp dynarec_jump_vaddr
.endm

.macro invalidate register
.globl dynarec_invalidate_\register
.hidden dynarec_invalidate_\register
dynarec_invalidate_\register:
    mov edi, \register
    jmp dynarec_invalidate_call
.endm

.macro entry name
.globl \name
.hidden \name
\name:
.endm

vector eax
vector ecx
vector edx
vector ebx
vector ebp
vector esi
vector edi

dynarec_jump_vaddr:
    call dynarec_get_addr_ht@PLT
    jmp rax

entry dynarec_verify_code
    add rsp, -8
    call dynarec_verify_dirty@PLT
    test eax, eax
    jne 1f
    add rsp, 8
    ret
1:
    mov edi, eax
    call dynarec_get_addr@PLT
    add rsp, 16
    jmp rax

entry dynarec_cc_interrupt
    add rsp, -56
    mov edi, ebx
    call dynarec_gen_interrupt@PLT
    mov ebx, edx
    add rsp, 56
    cmp rax, 1
    je 2f
    test rax, rax
    jne 1f
    ret
1:
    add rsp, 8
    jmp rax
2:
    add rsp, 8
    jmp dynarec_leave

entry dynarec_do_interrupt
    call dynarec_resume@PLT
    mov ebx, edx
    cmp rax, 1
    je dynarec_leave
    jmp rax

entry dynarec_fp_exception
    mov edi, eax
    call dynarec_cop1_unusable@PLT
    jmp rax

entry dynarec_jump_syscall
    mov edi, eax
    call dynarec_syscall@PLT
    jmp rax

entry dynarec_jump_eret
    mov edi, ebx
    call dynarec_eret@PLT
    mov ebx, edx
    cmp rax, 1
    je dynarec_leave
    jmp rax

entry dynarec_dyna_linker
    call dynarec_link@PLT
    jmp rax

entry dynarec_dyna_linker_ds
    call dynarec_link_ds@PLT
    jmp rax

entry dynarec_start
    push rbx
    push r12
    push r13
    push r14
    push r15
    push rbp
    add rsp, -56
    call dynarec_resume@PLT
    mov ebx, edx
    cmp rax, 1
    je dynarec_leave
    jmp rax

dynarec_leave:
    add rsp, 56
    pop rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

invalidate eax
invalidate ecx
invalidate edx
invalidate ebx
invalidate ebp
invalidate esi
invalidate edi

dynarec_invalidate_call:
    add rsp, -56
    call dynarec_invalidate_block@PLT
    add rsp, 56
    ret

.section .note.GNU-stack,"",@progbits
