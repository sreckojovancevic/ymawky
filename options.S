#include "defs.S"

### options.S -- Linux x86-64

.global options

.text
.balign 16

options:
    xor  edi, edi
    call do_path_checks

    ldr_l rdi, filename_str
    movzx eax, byte ptr [rdi]
    cmp  al, '*'
    je   L204

    call stat_path
    test eax, eax
    jnz  Lhfs_err
    cmp  edx, S_IFREG
    jne  L403
    jmp  L204

Lhfs_err:
    jmp  handle_fs_error

    L204:  mov rdi, 204
    xor rsi, rsi
    jmp reply_status
    L403:  mov rdi, 403
    xor rsi, rsi
    jmp reply_status
