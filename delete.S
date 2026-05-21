#include "defs.S"

### delete.S -- Linux x86-64
### Changes: AT_FDCWD=-100 (Linux), unlinkat flags, error convention

.global delete

.text
.balign 16

delete:
    xor  edi, edi
    call do_path_checks

    ldr_l rdi, filename_str
    movzx eax, byte ptr [rdi]
    cmp  al, '*'
    je   L400

    call stat_path
    test eax, eax
    jz   Ldelete_stat_ok
    jmp  Ldelete_stat_failed

Ldelete_stat_ok:
    cmp  edx, S_IFREG
    jne  L403

    # unlinkat(AT_FDCWD, filename, 0)  -- Linux AT_FDCWD = -100
    # AT_SYMLINK_NOFOLLOW is for symlinks in the path, not the target
    mov  rax, SYS_unlinkat
    mov  edi, AT_FDCWD     # -100 on Linux
    ldr_l rsi, filename_str
    xor  edx, edx          # flags = 0 (AT_SYMLINK_NOFOLLOW not needed here)
    syscall
    cmp  rax, -4095
    ja   Lunlink_failed
    jmp  L204

Ldelete_stat_failed:
Lunlink_failed:
    # on error, rax = -errno for syscalls# stat_path returns positive errno
    # unlinkat returns -errno, negate it
    cmp  rax, -4095
    ja   1f              # it's a syscall error (-errno)
    jmp  2f              # it's already positive (from stat_path)
1:
    neg  rax
2:
    cmp  eax, ENOENT
    je L204
    cmp  eax, EISDIR
    je L403
    cmp  eax, EACCES
    je L403
    cmp  eax, EPERM
    je L403
    cmp  eax, EROFS
    je L403
    cmp  eax, EBUSY
    je L409
    cmp  eax, ELOOP
    je L403
    jmp  L500

    L204:  mov rdi, 204
    xor rsi, rsi
    jmp reply_status
    L400:  mov rdi, 400
    xor rsi, rsi
    jmp reply_status
    L403:  mov rdi, 403
    xor rsi, rsi
    jmp reply_status
    L409:  mov rdi, 409
    xor rsi, rsi
    jmp reply_status
    L500:  mov rdi, 500
    xor rsi, rsi
    jmp reply_status
