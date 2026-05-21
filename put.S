#include "defs.S"

### put.S -- Linux x86-64
### Key changes from macOS:
###   - sigaction struct: {sa_handler, sa_flags, sa_restorer, sa_mask}
###     NO sa_tramp field! On Linux the kernel calls sa_handler directly.
###     We use SA_RESETHAND so we don't need sigreturn.
###   - renameatx_np -> renameat2(AT_FDCWD, old, AT_FDCWD, new, RENAME_NOREPLACE)
###   - unlink -> unlinkat(AT_FDCWD, path, 0)
###   - open flags: O_NOFOLLOW not O_NOFOLLOW_ANY
###   - syscall errors: rax = -errno

.global put

.data
.balign 8
put_read_timer:
    .quad 0
    .long 0
    .long 0
    .quad 0
    .long 0
    .long 0

.bss
.balign 8
filename_tmp_str: .skip 8
filename_tmp_len: .skip 8
tmp_fd:           .skip 8

.text
.balign 16

put:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub  rsp, 8

    xor  r12d, r12d
    mov  rbx, rdi
    mov  r13, rsi
    mov  r14, rdx

    xor  edi, edi
    call do_path_checks

    ldr_l rdi, filename_str
    movzx eax, byte ptr [rdi]
    cmp  al, '*'
    je   L400

    call stat_path
    test eax, eax
    jz   Ltarget_exists
    cmp  eax, ENOENT
    je   Ltarget_missing
    jmp  Lhfs_err

Ltarget_exists:
    cmp  edx, S_IFREG
    jne  L403
    xor  r12d, r12d
    jmp  0f

Ltarget_missing:
    mov  r12d, 1

0:
    mov  rdi, rbx
    mov  rsi, r13
    call parse_content_length
    jc   Lpcl_error
    mov  r15, rax

1:
    call make_tmp_file
    jc   L500
    str_l rax, filename_tmp_str
    str_l rdx, filename_tmp_len

    # open(tmp, O_WRONLY|O_CREAT|O_TRUNC|O_NOFOLLOW, 0644)
    mov  rax, SYS_open
    ldr_l rdi, filename_tmp_str
    mov  esi, O_WRONLY
    or   esi, O_CREAT
    or   esi, O_TRUNC
    or   esi, O_NOFOLLOW
    mov  edx, 0644
    syscall
    cmp  rax, -4095
    ja   Lhfs_err
    mov  rbp, rax
    str_l rax, tmp_fd

    mov  rdi, rax
    call stat_fd
    test eax, eax
    jnz  Lput_stat_failed

    # write body bytes already buffered
    mov  rdi, rbp
    lea  rsi, [rip + buf]
    add  rsi, r13
    mov  rdx, r14
    sub  rdx, r13
    cmp  rdx, r15
    jbe  2f
    mov  rdx, r15
2:
    call write_all
    jc   Lput_close_and_500
    sub  r15, rax
    test r15, r15
    jz   Lput_done

    # compute timeout
    mov  rax, r15
    xor  edx, edx
    mov  rcx, PUT_MIN_BPS
    div  rcx
    add  rax, PUT_GRACE_SECS

    lea  rcx, [rip + put_read_timer]
    mov  [rcx + 16], rax

    mov  rax, SYS_setitimer
    xor  edi, edi
    lea  rsi, [rip + put_read_timer]
    xor  edx, edx
    syscall

    ## Linux sigaction struct layout (kernel_sigaction):
    ##   offset  0: sa_handler  (8 bytes)
    ##   offset  8: sa_flags    (8 bytes)
    ##   offset 16: sa_restorer (8 bytes)  -- required when SA_RESTORER set
    ##   offset 24: sa_mask     (8 bytes)
    ##
    ## We use SA_RESETHAND (0x80000000) so the handler auto-resets to SIG_DFL
    ## after firing, avoiding the need for sigreturn.
    ## We also set SA_NODEFER (0x40000000) so SIGALRM isn't blocked during
    ## the handler (irrelevant since we exit in the handler, but cleaner).
    sub  rsp, 32
    lea  rax, [rip + Lput_sigalrm_handler]
    mov  qword ptr [rsp], rax        # sa_handler
    mov  dword ptr [rsp + 8], 0x80000000 # sa_flags = SA_RESETHAND
    mov  qword ptr [rsp + 16], 0       # sa_restorer = NULL
    mov  qword ptr [rsp + 24], 0       # sa_mask = 0

    mov  rax, SYS_sigaction
    mov  edi, SIGALRM
    mov  rsi, rsp
    xor  edx, edx
    mov  r10, 8                        # sigsetsize
    syscall
    add  rsp, 32
    cmp  rax, -4095
    ja   Lput_close_and_500

    mov  r11, BUF_SIZE

Lput_readwrite_loop:
    test r15, r15
    jz   Lput_done

    mov  rax, SYS_read
    ldr_l rdi, clientfd
    lea  rsi, [rip + buf]
    mov  rdx, r11
    cmp  rdx, r15
    jbe  3f
    mov  rdx, r15
3:
    syscall
    cmp  rax, -4095
    ja   Lput_read_failed

    mov  r9, rax
    sub  r15, rax

    mov  rdi, rbp
    lea  rsi, [rip + buf]
    mov  rdx, r9
    call write_all
    jc   Lput_close_and_500

    test r9, r9
    jz   Lput_read_zero
    jmp  Lput_readwrite_loop

Lput_read_failed:
    neg  rax               # positive errno
    cmp  eax, EINTR
    je   Lput_readwrite_loop

    mov  r8, rax
    call Lput_cleanup_tmp_file
    mov  rax, r8

    cmp  eax, EAGAIN
    je L408
    cmp  eax, ECONNRESET
    je Lchild_end
    cmp  eax, ETIMEDOUT
    je Lchild_end
    cmp  eax, ECONNABORTED
    je Lchild_end
    cmp  eax, EPIPE
    je Lchild_end
    cmp  eax, ENETDOWN
    je Lchild_end
    cmp  eax, ENETUNREACH
    je Lchild_end
    cmp  eax, ENETRESET
    je Lchild_end
    cmp  eax, EHOSTDOWN
    je Lchild_end
    cmp  eax, EHOSTUNREACH
    je Lchild_end
    jmp  L500

Lput_close_and_500:
    call Lput_cleanup_tmp_file
    jmp  L500

Lput_cleanup_tmp_file:
    mov  rax, SYS_close
    mov  rdi, rbp
    syscall
    mov  rax, SYS_unlink
    ldr_l rdi, filename_tmp_str
    syscall
    ret

## SIGALRM handler -- on Linux, called directly (no sa_tramp)
Lput_sigalrm_handler:
    mov  rax, SYS_close
    ldr_l rdi, tmp_fd
    syscall
    mov  rax, SYS_unlink
    ldr_l rdi, filename_tmp_str
    syscall
    jmp  L408

Lput_read_zero:
    test r15, r15
    jnz  3f
    jmp  Lput_done
3:
    mov  rax, SYS_close
    mov  rdi, rbp
    syscall
    mov  rax, SYS_unlink
    ldr_l rdi, filename_tmp_str
    syscall
    jmp  L400

Lput_done:
    # disarm timer
    lea  rcx, [rip + put_read_timer]
    mov  qword ptr [rcx + 16], 0
    mov  rax, SYS_setitimer
    xor  edi, edi
    lea  rsi, [rip + put_read_timer]
    xor  edx, edx
    syscall

    mov  rax, SYS_close
    mov  rdi, rbp
    syscall

    # renameat2: RENAME_NOREPLACE for new files, flags=0 (overwrite) for existing
    mov  rax, SYS_renameat2
    mov  edi, AT_FDCWD
    ldr_l rsi, filename_tmp_str
    mov  edx, AT_FDCWD
    ldr_l r10, filename_str
    xor  r8d, r8d             # flags=0 (overwrite ok for existing files)
    test r12, r12
    jz   1f                   # r12=0 means file existed, use overwrite
    mov  r8d, RENAME_NOREPLACE # r12=1 means new file, prevent overwrite race
1:
    syscall
    cmp  rax, -4095
    ja   2f

    test r12, r12
    jnz  L201
    jmp  L204

2:
    neg  rax
    mov  r8, rax
    
    mov  rax, SYS_unlink
    ldr_l rdi, filename_tmp_str
    syscall
    mov  rax, r8
    jmp  handle_fs_error

Lput_stat_failed:
    test rbp, rbp
    jz   3f
    mov  r8, rax
    call Lput_cleanup_tmp_file
    mov  rax, r8
3:
    jmp  handle_fs_error

Lpcl_error:
    cmp  eax, 1
    je L400
    cmp  eax, 0
    je L411
    cmp  eax, 2
    je L413
    jmp  L500

Lchild_end: jmp child_end
Lhfs_err:
    neg  rax
    jmp  handle_fs_error
    L201:  mov rdi, 201
    xor rsi, rsi
    jmp reply_status
    L204:  mov rdi, 204
    xor rsi, rsi
    jmp reply_status
    L400:  mov rdi, 400
    xor rsi, rsi
    jmp reply_status
    L403:  mov rdi, 403
    xor rsi, rsi
    jmp reply_status
    L408:  mov rdi, 408
    xor rsi, rsi
    jmp reply_status
    L411:  mov rdi, 411
    xor rsi, rsi
    jmp reply_status
    L413:  mov rdi, 413
    xor rsi, rsi
    jmp reply_status
    L500:  mov rdi, 500
    xor rsi, rsi
    jmp reply_status
