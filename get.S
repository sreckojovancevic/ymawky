#include "defs.S"

### get.S -- Linux x86-64
### Changes: syscall error convention, O_NOFOLLOW, mmap flags

.global get
.global head

.data
.balign 8
good_response_tail:
    .ascii "\r\nAllow: GET, HEAD, OPTIONS, DELETE, PUT\r\nAccept-Ranges: bytes\r\nServer: ymawky\r\n\r\n"
.equ good_response_tail_len, . - good_response_tail

.text
.balign 16

## ─── get_setup ────────────────────────────────────────────────────────────────
## output: rax=file_size, rdx=st_mode# file_des set
get_setup:
    push rbp
    push rbx
    sub  rsp, 8

    mov  edi, 1
    call do_path_checks

    ldr_l rdi, filename_str
    movzx eax, byte ptr [rdi]
    cmp  al, '*'
    je   L400

    # open(filename, O_RDONLY | O_NOFOLLOW)
    mov  rax, SYS_open
    ldr_l rdi, filename_str
    mov  esi, O_RDONLY
    or   esi, O_NOFOLLOW
    syscall
    cmp  rax, -4095
    ja   Lhfs_err_gs

    str_l rax, file_des

    mov  rdi, rax
    call stat_fd           # rax=err rdx=mode rcx=size
    test eax, eax
    jnz  Lhfs_err_gs

    cmp  edx, S_IFREG
    je   Lgs_epilogue
    cmp  edx, S_IFDIR
    je   Lgs_epilogue
    jmp  L403

Lgs_epilogue:
    mov  rax, rcx
    add  rsp, 8
    pop  rbx
    pop  rbp
    ret

Lhfs_err_gs:
    # rax is -errno from open()# negate to get positive errno for handle_fs_error
    neg  rax
    jmp  handle_fs_error


## ─── head ─────────────────────────────────────────────────────────────────────
head:
    call get_setup
    mov  rdi, rax
    mov  rsi, -1
    mov  rdx, -1
    mov  rcx, 200
    call build_header
    jc   L500

    ldr_l rdi, clientfd
    lea  rsi, [rip + header_buf]
    ldr_l rdx, header_len
    call write_all
    jmp  child_end


## ─── get ──────────────────────────────────────────────────────────────────────
get:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub  rsp, 8

    mov  rbx, rdi
    mov  r14, rsi

    call get_setup
    cmp  edx, S_IFDIR
    je   Ldir_list

    mov  r12, rax

    mov  rdi, rbx
    mov  rsi, r14
    call parse_range
    jc   Lno_range

    mov  r13, rax
    mov  r15, rdx

    cmp  r13, -1
    je   Lsuffix_range
    test r12, r12
    jz   L416
    cmp  r15, -1
    je   Lopen_range

    cmp  r13, r12
    jae  L416
    lea  rax, [r12 - 1]
    cmp  r15, rax
    cmova r15, rax
    jmp  Lbuild_ranged_header

Lsuffix_range:
    test r15, r15
    jz   L416
    test r12, r12
    jz   Lno_range
    cmp  r15, r12
    jb   1f
    xor  r13d, r13d
    lea  r15, [r12 - 1]
    jmp  Lbuild_ranged_header
1:
    mov  r13, r12
    sub  r13, r15
    lea  r15, [r12 - 1]
    jmp  Lbuild_ranged_header

Lopen_range:
    cmp  r13, r12
    jae  L416
    lea  r15, [r12 - 1]
    jmp  Lbuild_ranged_header

Lno_range:
    push rax
    push rdi
    push rsi
    push rdx
    mov  rax, SYS_write
    mov  rdi, 1
    mov  edx, 4
    syscall
    pop  rdx
    pop  rsi
    pop  rdi
    pop  rax
    xor  r13d, r13d
    lea  r15, [r12 - 1]
    mov  rdi, r12
    mov  rsi, -1
    mov  rdx, -1
    mov  rcx, 200
    call build_header
    jc   L500
    jmp  Lmmap_start

Lbuild_ranged_header:
    cmp  r13, r12
    jae  L416
    mov  rdi, r12
    mov  rsi, r13
    mov  rdx, r15
    mov  rcx, 206
    call build_header
    jc   L500

Lmmap_start:
    test r12, r12
    jz   1f

    mov  rax, SYS_mmap
    xor  rdi, rdi
    mov  rsi, r12
    mov  edx, PROT_READ
    mov  r10d, MAP_PRIVATE
    ldr_l r8, file_des
    xor  r9d, r9d
    syscall
    cmp  rax, -4095
    ja   L500
    mov  rbp, rax

1:
    ldr_l rdi, clientfd
    lea  rsi, [rip + header_buf]
    ldr_l rdx, header_len
    call write_all
    jc   2f

    test r12, r12
    jz   2f

    ldr_l rdi, clientfd
    lea  rsi, [rbp + r13]
    mov  rdx, r15
    sub  rdx, r13
    inc  rdx
    call write_all

2:
    test r12, r12
    jz   Lget_end
    mov  rax, SYS_munmap
    mov  rdi, rbp
    mov  rsi, r12
    syscall

Lget_end:
    add  rsp, 8
    pop  r15
    pop  r14
    pop  r13
    pop  r12
    pop  rbx
    pop  rbp
    jmp  child_end

    L400:  mov rdi, 400
    xor rsi, rsi
    jmp reply_status
    L403:  mov rdi, 403
    xor rsi, rsi
    jmp reply_status
    L416:  mov rdi, 416
    xor rsi, rsi
    jmp reply_status
    L500:  mov rdi, 500
    xor rsi, rsi
    jmp reply_status

Ldir_list:
    ldr_l rdi, file_des
    ldr_l rsi, filename_str
    ldr_l rdx, filename_len
    jmp  dir_listing
