#include "defs.S"

### util.S -- Linux x86-64
###
### Critical difference from macOS: Linux syscalls return -errno in rax on
### error (no carry flag). We use:
###   cmp rax, -4095 / ja Lerror
### After detecting an error, negate rax to get the positive errno:
###   neg rax
###
### Also: atoi is implemented here since we have no libc on Linux.

.global write_all
.global itoa
.global atoi
.global atoi_n
.global strlen
.global memcpy
.global streqn_i
.global streqn

.bss
itoa_buf: .skip 20

.text
.balign 16

## ─── write_all ────────────────────────────────────────────────────────────────
## write(fd, buf, n) looping on partial writes.
## input:  rdi=fd  rsi=buf  rdx=nbytes
## output: rax=total written# CF set on error (errno in rax via neg)
write_all:
    push rbx
    push r12
    push r13

    mov  rbx, rdi
    mov  r12, rsi
    mov  r13, rdx
    xor  r15d, r15d

    test r13, r13
    jz   wa_done

wa_loop:
    mov  rax, SYS_write
    mov  rdi, rbx
    mov  rsi, r12
    mov  rdx, r13
    syscall

    cmp  rax, -4095
    ja   wa_fail

    add  r15, rax
    sub  r13, rax
    add  r12, rax
    test r13, r13
    jnz  wa_loop

wa_done:
    mov  rax, r15
    clc
    jmp  wa_epilogue

wa_fail:
    neg  rax               # rax = positive errno
    cmp  eax, EINTR
    je   wa_loop
    stc

wa_epilogue:
    pop  r13
    pop  r12
    pop  rbx
    ret


## ─── itoa ─────────────────────────────────────────────────────────────────────
## input:  rdi=number
## output: rax=string ptr, rdx=length
itoa:
    lea  rsi, [rip + itoa_buf]
    add  rsi, 20
    xor  ecx, ecx
    mov  r8d, 10

    test rdi, rdi
    jnz  1f
    dec  rsi
    mov  byte ptr [rsi], '0'
    mov  rax, rsi
    mov  edx, 1
    ret

1:
    test rdi, rdi
    jz   2f
    mov  rax, rdi
    xor  edx, edx
    div  r8
    add  rdx, '0'
    dec  rsi
    mov  [rsi], dl
    inc  ecx
    mov  rdi, rax
    jmp  1b

2:
    mov  rax, rsi
    mov  rdx, rcx
    ret


## ─── atoi ─────────────────────────────────────────────────────────────────────
## Convert NULL-terminated string to integer (no libc needed).
## input:  rdi=string
## output: rax=integer# CF set on error
atoi:
    xor  rax, rax
    xor  ecx, ecx
    mov  r8d, 10

1:
    cmp  ecx, 19
    jae  atoi_error
    movzx edx, byte ptr [rdi]
    test dl, dl
    jz   atoi_ok
    cmp  dl, '0'
    jb   atoi_error
    cmp  dl, '9'
    ja   atoi_error
    imul rax, r8
    sub  edx, '0'
    add  rax, rdx
    inc  rdi
    inc  ecx
    jmp  1b

atoi_ok:
    clc
    ret

atoi_error:
    xor  eax, eax
    stc
    ret


## ─── atoi_n ───────────────────────────────────────────────────────────────────
## input:  rdi=string  rsi=length
## output: rax=integer# CF set on error
atoi_n:
    cmp  rsi, 19
    jae  atoi_n_error

    xor  rax, rax
    mov  r8d, 10

2:
    test rsi, rsi
    jz   atoi_n_ok
    movzx edx, byte ptr [rdi]
    cmp  dl, '0'
    jb   atoi_n_error
    cmp  dl, '9'
    ja   atoi_n_error
    imul rax, r8
    sub  edx, '0'
    add  rax, rdx
    inc  rdi
    dec  rsi
    jmp  2b

atoi_n_ok:
    clc
    ret

atoi_n_error:
    xor  eax, eax
    stc
    ret


## ─── memcpy ───────────────────────────────────────────────────────────────────
## input:  rdi=dst  rsi=src  rdx=len
## output: rax=dst+len (one past last written)
memcpy:
    test rdx, rdx
    jz   mc_done
mc_loop:
    movzx eax, byte ptr [rsi]
    mov  [rdi], al
    inc  rsi
    inc  rdi
    dec  rdx
    jnz  mc_loop
mc_done:
    mov  rax, rdi
    ret


## ─── strlen ───────────────────────────────────────────────────────────────────
## input:  rsi=string
## output: rax=length
strlen:
    xor  eax, eax
1:
    movzx ecx, byte ptr [rsi + rax]
    test cl, cl
    jz   2f
    inc  rax
    jmp  1b
2:
    ret


## ─── streqn_i ─────────────────────────────────────────────────────────────────
## Case-insensitive compare up to rdx bytes.
## input:  rdi=str1  rsi=str2  rdx=maxlen
## output: rax=1 match, 0 no match
streqn_i:
    test rdx, rdx
    jz   streqn_i_match
1:
    movzx ecx, byte ptr [rdi]
    movzx r8d, byte ptr [rsi]
    test cl, cl
    jnz  2f
    test r8b, r8b
    jz   streqn_i_match
    jmp  streqn_i_no_match
2:
    test r8b, r8b
    jz   streqn_i_no_match
    or   cl,  0x20
    or   r8b, 0x20
    cmp  cl, r8b
    jne  streqn_i_no_match
    dec  rdx
    jz   streqn_i_match
    inc  rdi
    inc  rsi
    jmp  1b

streqn_i_match:
    mov  eax, 1
    ret

streqn_i_no_match:
    xor  eax, eax
    ret


## ─── streqn ───────────────────────────────────────────────────────────────────
## input:  rdi=str1  rsi=str2  rdx=maxlen
## output: rax=1 match, 0 no match
streqn:
    movzx ecx, byte ptr [rdi]
    movzx r8d, byte ptr [rsi]
    cmp  cl, r8b
    jne  streqn_no_match
    test cl, cl
    jz   streqn_match
    dec  rdx
    jz   streqn_match
    inc  rdi
    inc  rsi
    jmp  streqn

streqn_match:
    mov  eax, 1
    ret

streqn_no_match:
    xor  eax, eax
    ret
