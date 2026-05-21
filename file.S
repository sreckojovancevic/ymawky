#include "defs.S"

### file.S -- Linux x86-64
### Key changes from macOS version:
###   - fstat/stat syscall numbers differ
###   - struct stat offsets: st_mode @24, st_size @48 (macOS: @4, @96)
###   - O_NOFOLLOW instead of O_NOFOLLOW_ANY
###   - Linux syscall errors: rax = -errno, check with cmp rax,-4095/ja

.macro mime_entry ext, mime
99:
    .asciz "\ext"
    .space 8  - (. - 99b)
    .asciz "\mime"
    .space 96 - (. - 99b)
.endm

.global stat_fd
.global stat_path
.global get_filetype
.global check_path_traversal
.global check_path_safety
.global decode_url

.data
file_types:
    mime_entry ".html",  "text/html; charset=utf-8"
    mime_entry ".htm",   "text/html; charset=utf-8"
    mime_entry ".css",   "text/css; charset=utf-8"
    mime_entry ".csv",   "text/csv; charset=utf-8"
    mime_entry ".xml",   "text/xml; charset=utf-8"
    mime_entry ".js",    "text/javascript; charset=utf-8"
    mime_entry ".json",  "application/json"
    mime_entry ".wasm",  "application/wasm"
    mime_entry ".mjs",   "text/javascript; charset=utf-8"
    mime_entry ".map",   "application/json"
    mime_entry ".png",   "image/png"
    mime_entry ".jpg",   "image/jpeg"
    mime_entry ".jpeg",  "image/jpeg"
    mime_entry ".gif",   "image/gif"
    mime_entry ".svg",   "image/svg+xml"
    mime_entry ".ico",   "image/x-icon"
    mime_entry ".webp",  "image/webp"
    mime_entry ".avif",  "image/avif"
    mime_entry ".bmp",   "image/bmp"
    mime_entry ".tiff",  "image/tiff"
    mime_entry ".apng",  "image/apng"
    mime_entry ".woff",  "font/woff"
    mime_entry ".woff2", "font/woff2"
    mime_entry ".ttf",   "font/ttf"
    mime_entry ".otf",   "font/otf"
    mime_entry ".txt",   "text/plain; charset=utf-8"
    mime_entry ".pdf",   "application/pdf"
    mime_entry ".doc",   "application/msword"
    mime_entry ".docx",  "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
    mime_entry ".epub",  "application/epub+zip"
    mime_entry ".rtf",   "application/rtf"
    mime_entry ".mp4",   "video/mp4"
    mime_entry ".webm",  "video/webm"
    mime_entry ".mkv",   "video/x-matroska"
    mime_entry ".avi",   "video/x-msvideo"
    mime_entry ".mov",   "video/quicktime"
    mime_entry ".mp3",   "audio/mpeg"
    mime_entry ".ogg",   "audio/ogg"
    mime_entry ".wav",   "audio/wav"
    mime_entry ".flac",  "audio/flac"
    mime_entry ".aac",   "audio/aac"
    mime_entry ".m4a",   "audio/mp4"
    mime_entry ".opus",  "audio/opus"
    mime_entry ".zip",   "application/zip"
    mime_entry ".gz",    "application/gzip"
    mime_entry ".tar",   "application/x-tar"
    mime_entry ".7z",    "application/x-7z-compressed"
    mime_entry ".bz2",   "application/x-bzip2"
    mime_entry ".rar",   "application/vnd.rar"
    .byte 0

unknown_ct: .ascii "text/plain; charset=utf-8"
.equ unknown_ct_len, . - unknown_ct

.text
.balign 16

## ─── stat_fd ──────────────────────────────────────────────────────────────────
## fstat(fd, buf)
## input:  rdi=fd
## output: rax=0 success / errno on fail, rdx=st_mode masked, rcx=st_size
stat_fd:
    sub  rsp, STAT_SIZE + 8    # stat buf + alignment

    mov  rax, SYS_fstat
    # rdi already = fd
    mov  rsi, rsp
    syscall

    cmp  rax, -4095
    ja   Lstat_fd_failed

    movzx edx, word ptr [rsp + OFF_ST_MODE]  # st_mode at offset 24
    and  edx, 0xF000                          # mask S_IFMT
    mov  rcx, [rsp + OFF_ST_SIZE]             # st_size at offset 48
    xor  eax, eax
    jmp  Lstat_fd_end

Lstat_fd_failed:
    neg  rax               # positive errno
    xor  edx, edx
    xor  ecx, ecx

Lstat_fd_end:
    add  rsp, STAT_SIZE + 8
    ret


## ─── stat_path ────────────────────────────────────────────────────────────────
## stat(path, buf)
## input:  rdi=path
## output: rax=0 / errno, rdx=st_mode masked, rcx=st_size
stat_path:
    sub  rsp, STAT_SIZE + 8

    mov  rax, SYS_stat
    # rdi already = path
    mov  rsi, rsp
    syscall

    cmp  rax, -4095
    ja   Lstat_path_failed

    movzx edx, word ptr [rsp + OFF_ST_MODE]
    and  edx, 0xF000
    mov  rcx, [rsp + OFF_ST_SIZE]
    xor  eax, eax
    jmp  Lstat_path_end

Lstat_path_failed:
    neg  rax
    xor  edx, edx
    xor  ecx, ecx

Lstat_path_end:
    add  rsp, STAT_SIZE + 8
    ret


## ─── check_path_traversal ─────────────────────────────────────────────────────
## input:  rdi=filename  rsi=length
## output: rax=1 safe, 0 unsafe
check_path_traversal:
    xor  ecx, ecx
    xor  r8d, r8d
    xor  r9d, r9d

Lloop:
    cmp  rcx, rsi
    jge  Lcheck_segment
    movzx eax, byte ptr [rdi + rcx]
    cmp  al, '/'
    je   Lcheck_segment
    test al, al
    jz   Lcheck_segment
    inc  rcx
    inc  r9
    cmp  al, '.'
    je   2f
    jmp  Lloop
2:
    inc  r8
    jmp  Lloop

Lcheck_segment:
    cmp  r8, r9
    je   Lequal_length
3:
    xor  r8d, r8d
    xor  r9d, r9d
    cmp  rcx, rsi
    jge  Lno_path_traversal
    inc  rcx
    jmp  Lloop

Lequal_length:
    cmp  r8, 2
    je   Lpath_traversal
    jmp  3b

Lno_path_traversal:
    mov  eax, 1
    ret

Lpath_traversal:
    xor  eax, eax
    ret


## ─── check_path_safety ────────────────────────────────────────────────────────
## input:  rdi=path  rsi=length
## output: rax=1 safe, 0 unsafe
check_path_safety:
    test rsi, rsi
    jz   Lsafe
    movzx eax, byte ptr [rdi]
    cmp  al, 0x1F
    jle  Lunsafe
    cmp  al, 0x7F
    jge  Lunsafe
    dec  rsi
    inc  rdi
    jmp  check_path_safety

Lsafe:
    mov  eax, 1
    ret

Lunsafe:
    xor  eax, eax
    ret


## ─── get_filetype ─────────────────────────────────────────────────────────────
## input:  rdi=filename  rsi=length
## output: rax=MIME ptr, rdx=length
get_filetype:
    push rbp
    push rbx
    push r12
    push r13
    sub  rsp, 8

    mov  rbx, rdi
    mov  r12, rsi
    add  rdi, rsi

1:
    cmp  rdi, rbx
    je   Lreturn_unknown
    dec  rdi
    movzx eax, byte ptr [rdi]
    cmp  al, '.'
    jne  1b

    mov  r13, rdi

    lea  rbx, [rip + file_types]
1:
    movzx eax, byte ptr [rbx]
    test al, al
    jz   Lreturn_unknown

    mov  rdi, r13
    mov  rsi, rbx
    mov  edx, 8
    call streqn_i
    cmp  eax, 1
    je   Lmatch_ft

    add  rbx, 96
    jmp  1b

Lmatch_ft:
    lea  rax, [rbx + 8]
    mov  rsi, rax
    call strlen
    mov  rdx, rax
    lea  rax, [rbx + 8]
    jmp  Lreturn_ft

Lreturn_unknown:
    lea  rax, [rip + unknown_ct]
    mov  edx, unknown_ct_len

Lreturn_ft:
    add  rsp, 8
    pop  r13
    pop  r12
    pop  rbx
    pop  rbp
    ret


## ─── decode_url ───────────────────────────────────────────────────────────────
## input:  rdi=string  rsi=length
## output: rax=decoded ptr, rdx=decoded length
decode_url:
    push rbx
    push r12
    push r13

    mov  rbx, rdi
    mov  r12, rdi
    mov  r13, rsi
    xor  ecx, ecx

Ldecode_loop:
    movzx eax, byte ptr [rbx]
    test al, al
    jz   Ldecode_end
    cmp  al, '%'
    je   Lencoded_char
    mov  [r12 + rcx], al
    inc  rcx
    dec  r13
    test r13, r13
    jz   Ldecode_end
    inc  rbx
    jmp  Ldecode_loop

Lencoded_char:
    cmp  r13, 3
    jl   Lbad_end
    movzx eax, byte ptr [rbx + 1]
    call hex_to_val
    test r8d, r8d
    jnz  Lbad_end
    shl  al, 4
    mov  r9b, al
    movzx eax, byte ptr [rbx + 2]
    call hex_to_val
    test r8d, r8d
    jnz  Lbad_end
    or   al, r9b
    test al, al
    jz   Lbad_end
    mov  [r12 + rcx], al
    inc  rcx
    sub  r13, 3
    test r13, r13
    jle  Ldecode_end
    add  rbx, 3
    jmp  Ldecode_loop

hex_to_val:
    or   al, 0x20
    cmp  al, '0'
    jl htv_bad
    cmp  al, '9'
    jle htv_digit
    cmp  al, 'a'
    jl htv_bad
    cmp  al, 'f'
    jg htv_bad
    xor  r8d, r8d
    sub  al, 'a' - 10
    ret
htv_digit:
    xor  r8d, r8d
    sub  al, '0'
    ret
htv_bad:
    mov  r8d, 1
    ret

Ldecode_end:
    lea  rax, [r12]
    mov  rdx, rcx
    mov  byte ptr [r12 + rcx], 0
    jmp  Ldecode_epilogue

Lbad_end:
    xor  eax, eax
    xor  edx, edx

Ldecode_epilogue:
    pop  r13
    pop  r12
    pop  rbx
    ret
