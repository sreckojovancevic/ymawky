#include "defs.S"

### directory.S -- x86-64 macOS translation

.global dir_listing

.data
listing_head_p1: .ascii "<!DOCTYPE html><html><head><style>body{background:#1a1a2e;color:#c9b0ff;font-family:\"Arial Rounded MT Bold\",\"Helvetica Rounded\",system-ui,sans-serif;font-weight:400;margin:0;height:100vh;overflow:hidden}.heading{position:absolute;top:0;left:0;right:15px;width:100vw;height:50vh;display:flex;flex-direction:column;justify-content:center;align-items:center;text-align:center}.heading h1{font-size:6em;margin:0;font-weight:400}a{margin-left:20px;font-weight:400;color:#c9b0ff;top:0;left:15px}a:visited{color:#666}.footer{position:absolute;bottom:5px;left:0;width:100vw;text-align:center;color:#666;font-size:.8em}</style><title>"
.equ listing_head_p1_len, . - listing_head_p1
listing_base_p1: .ascii "</title><base href=\"/"
.equ listing_base_p1_len, . - listing_base_p1
listing_base_p2: .ascii "/\">"
.equ listing_base_p2_len, . - listing_base_p2
listing_head_p2: .ascii "</head><body><h1>Index of "
.equ listing_head_p2_len, . - listing_head_p2
listing_head_p3: .ascii "/</h1>"
.equ listing_head_p3_len, . - listing_head_p3
listing_chunk_p1: .ascii "<a href=\""
.equ listing_chunk_p1_len, . - listing_chunk_p1
listing_chunk_p2: .ascii "\">"
.equ listing_chunk_p2_len, . - listing_chunk_p2
listing_chunk_p3: .ascii "</a><br>"
.equ listing_chunk_p3_len, . - listing_chunk_p3
listing_tail: .ascii "</body><div class=\"footer\"><small>ymawky :: hand-rolled x86-64</small></div></html>"
.equ listing_tail_len, . - listing_tail

crlf: .ascii "\r\n"
.equ crlf_len, . - crlf
content_end: .ascii "0\r\n\r\n"
.equ content_end_len, . - content_end

encoded_quote: .ascii "&quot;"
.equ encoded_quote_len, . - encoded_quote
encoded_apost: .ascii "&#39;"
.equ encoded_apost_len, . - encoded_apost
encoded_amp: .ascii "&amp;"
.equ encoded_amp_len, . - encoded_amp
encoded_gt: .ascii "&gt;"
.equ encoded_gt_len, . - encoded_gt
encoded_lt: .ascii "&lt;"
.equ encoded_lt_len, . - encoded_lt

dir_header: .ascii "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nTransfer-Encoding: chunked\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\nAllow: GET, HEAD, OPTIONS, DELETE, PUT\r\nAccept-Ranges: bytes\r\nServer: ymawky\r\n\r\n"
.equ dir_header_len, . - dir_header

hex_digits: .ascii "0123456789ABCDEF"

.bss
.balign 8
hex_itoa_buf: .skip 16
.equ chunk_buf_size, 4096
chunk_buf: .skip chunk_buf_size

.text
.balign 16

## ─── append_literal ───────────────────────────────────────────────────────────
## Append bytes to chunk_buf, with overflow check.
## input:  rdi=dest_current  rsi=source  rdx=len
## output: rax=new dest_current# CF on overflow
append_literal:
    push rbx
    push r12

    mov  rbx, rdi
    mov  r12, rsi

    lea  rcx, [rip + chunk_buf]
    mov  rax, rbx
    sub  rax, rcx          # bytes used so far
    mov  r8, chunk_buf_size
    sub  r8, rax           # remaining

    cmp  r8, rdx
    jb   1f

    mov  rdi, rbx
    mov  rsi, r12
    # rdx already set
    call memcpy
    clc
    jmp  2f
1:
    mov  rax, rbx
    stc
2:
    pop  r12
    pop  rbx
    ret


## ─── href_encode ──────────────────────────────────────────────────────────────
## input:  rdi=dst  rsi=src  rdx=dst_remaining  rcx=src_len  r8=allow_slash
## output: rax=new dst ptr, rdx=bytes written# CF on overflow
href_encode:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub  rsp, 8

    mov  rbx, rdi          # dst current
    mov  r15, rdi          # dst start
    mov  r12, rsi          # src current
    mov  r13, rdx          # dst remaining
    mov  r14, rcx          # src remaining
    # r8 = allow_slash

href_encode_loop:
    test r14, r14
    jz   href_done
    test r13, r13
    jz   href_overflow

    movzx eax, byte ptr [r12]
    inc  r12
    dec  r14

    cmp  al, 'A'
    jl href_check_lower
    cmp  al, 'Z'
    jle href_raw
href_check_lower:
    cmp  al, 'a'
    jl href_check_digit
    cmp  al, 'z'
    jle href_raw
href_check_digit:
    cmp  al, '0'
    jl href_check_punct
    cmp  al, '9'
    jle href_raw
href_check_punct:
    cmp  al, '-'
    je href_raw
    cmp  al, '.'
    je href_raw
    cmp  al, '_'
    je href_raw
    cmp  al, '~'
    je href_raw
    test r8, r8
    jz   href_percent
    cmp  al, '/'
    je href_raw
    jmp  href_percent

href_raw:
    mov  [rbx], al
    inc  rbx
    dec  r13
    jmp  href_encode_loop

href_percent:
    cmp  r13, 3
    jb   href_overflow
    lea  rcx, [rip + hex_digits]
    mov  byte ptr [rbx], '%'
    inc  rbx
    movzx edx, al
    shr  edx, 4
    and  edx, 0xF
    movzx edx, byte ptr [rcx + rdx]
    mov  [rbx], dl
    inc  rbx
    movzx edx, al
    and  edx, 0xF
    movzx edx, byte ptr [rcx + rdx]
    mov  [rbx], dl
    inc  rbx
    sub  r13, 3
    jmp  href_encode_loop

href_overflow:
    mov  rax, rbx
    mov  rdx, rbx
    sub  rdx, r15
    stc
    jmp  href_epilogue

href_done:
    mov  rax, rbx
    mov  rdx, rbx
    sub  rdx, r15
    clc

href_epilogue:
    add  rsp, 8
    pop  r15
    pop  r14
    pop  r13
    pop  r12
    pop  rbx
    pop  rbp
    ret


## ─── body_encode ──────────────────────────────────────────────────────────────
## HTML-encode for body text (& < > " ')
## input:  rdi=dst  rsi=src  rdx=dst_len  rcx=src_len
## output: rax=new dst ptr, rdx=bytes written# CF on overflow
body_encode:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    sub  rsp, 8

    mov  rbx, rdi          # dst current
    mov  rbp, rdi          # dst start
    mov  r12, rsi          # src
    mov  r13, rdx          # dst remaining
    mov  r14, rcx          # src remaining

body_encode_loop:
    test r14, r14
    jz   Lbe_done
    test r13, r13
    jz   Lbe_overflow

    movzx eax, byte ptr [r12]
    inc  r12
    dec  r14

    cmp  al, '&'
    je Lamp
    cmp  al, '"';  je Lquot
    cmp  al, '>'
    je Lgt
    cmp  al, '<'
    je Llt
    cmp  al, 0x27
    je Lapost

    mov  [rbx], al
    inc  rbx
    dec  r13
    jmp  body_encode_loop

Lamp:
    lea  rsi, [rip + encoded_amp]
    mov  edx, encoded_amp_len
    jmp  Lcopy_enc
Lquot:
    lea  rsi, [rip + encoded_quote]
    mov  edx, encoded_quote_len
    jmp  Lcopy_enc
Lgt:
    lea  rsi, [rip + encoded_gt]
    mov  edx, encoded_gt_len
    jmp  Lcopy_enc
Llt:
    lea  rsi, [rip + encoded_lt]
    mov  edx, encoded_lt_len
    jmp  Lcopy_enc
Lapost:
    lea  rsi, [rip + encoded_apost]
    mov  edx, encoded_apost_len

Lcopy_enc:
    cmp  r13, rdx
    jb   Lbe_overflow
    sub  r13, rdx
    mov  rdi, rbx
    # rsi, rdx already set
    call memcpy
    mov  rbx, rax
    jmp  body_encode_loop

Lbe_overflow:
    mov  rax, rbx
    mov  rdx, rbx
    sub rdx, rbp
    stc
    jmp 2f
Lbe_done:
    mov  rax, rbx
    mov  rdx, rbx
    sub rdx, rbp
    clc
2:
    sub  rdx, rbp
    add  rsp, 8
    pop  r14
    pop  r13
    pop  r12
    pop  rbx
    pop  rbp
    ret


## ─── hex_itoa ─────────────────────────────────────────────────────────────────
## input:  rdi=number  rsi=buf
## output: rax=digit_count  rsi=ptr to start of string
hex_itoa:
    mov  ecx, 8
    add  rsi, 8
    xor  r8d, r8d

Lhex_loop:
    mov  eax, edi
    and  eax, 0xF
    cmp  al, 10
    jl   Lhex_digit
    add  al, 'a' - 10
    jmp  Lhex_store
Lhex_digit:
    add  al, '0'
Lhex_store:
    dec  rsi
    mov  [rsi], al
    inc  r8d
    shr  edi, 4
    test edi, edi
    jnz  Lhex_loop

    mov  eax, r8d
    ret


## ─── write_with_chunk_length ──────────────────────────────────────────────────
## Write a chunk (hex size + \r\n + content + \r\n).
## input:  rdi=fd  rsi=content  rdx=length
write_with_chunk_length:
    push rbx
    push r12
    push r13

    mov  rbx, rdi
    mov  r12, rsi
    mov  r13, rdx

    # hex encode the length
    mov  rdi, r13
    lea  rsi, [rip + hex_itoa_buf]
    call hex_itoa          # rax=ndigits rsi=ptr

    mov  rdi, rbx
    # rsi from hex_itoa
    mov  rdx, rax
    call write_all

    mov  rdi, rbx
    lea  rsi, [rip + crlf]
    mov  edx, crlf_len
    call write_all

    mov  rdi, rbx
    mov  rsi, r12
    mov  rdx, r13
    call write_all

    mov  rdi, rbx
    lea  rsi, [rip + crlf]
    mov  edx, crlf_len
    call write_all

    pop  r13
    pop  r12
    pop  rbx
    ret


## ─── write_chunk ──────────────────────────────────────────────────────────────
## Write one directory entry as an HTML chunk.
## input:  rdi=filename  rsi=namelen  rdx=d_type
write_chunk:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    sub  rsp, 8

    mov  rbx, rdi          # filename
    mov  r12, rsi          # namelen
    mov  r13, rdx          # d_type

    # <a href="
    lea  rdi, [rip + chunk_buf]
    lea  rsi, [rip + listing_chunk_p1]
    mov  edx, listing_chunk_p1_len
    call append_literal
    jc   wc_overflow
    mov  r14, rax

    # href-encode the filename (no slash encoding)
    lea  rdi, [rip + chunk_buf]
    sub  rdx, r14
    sub  rdx, rdi
    mov  rdi, r14
    mov  rsi, rbx
    mov  rdx, chunk_buf_size
    lea  rcx, [rip + chunk_buf]
    sub  rdx, r14
    add  rdx, rcx
    # simpler: compute remaining
    lea  rcx, [rip + chunk_buf]
    mov  rdx, chunk_buf_size
    mov  r8, r14
    sub  r8, rcx           # used
    sub  rdx, r8           # remaining
    mov  rcx, r12
    xor  r8d, r8d          # don't allow slash
    call href_encode
    jc   wc_overflow
    mov  r14, rax

    # append '/' for directories
    cmp  r13d, DT_DIR
    jne  1f
    lea  rcx, [rip + chunk_buf]
    mov  rdx, chunk_buf_size
    sub  rdx, r14
    add  rdx, rcx
    test rdx, rdx
    jz   wc_overflow
    mov  byte ptr [r14], '/'
    inc  r14
1:
    # ">
    mov  rdi, r14
    lea  rsi, [rip + listing_chunk_p2]
    mov  edx, listing_chunk_p2_len
    call append_literal
    jc   wc_overflow
    mov  r14, rax

    # body-encode filename
    lea  rcx, [rip + chunk_buf]
    mov  rdx, chunk_buf_size
    mov  r8, r14
    sub  r8, rcx
    sub  rdx, r8
    mov  rdi, r14
    mov  rsi, rbx
    mov  rcx, r12
    call body_encode
    jc   wc_overflow
    mov  r14, rax

    # '/' for dirs again
    cmp  r13d, DT_DIR
    jne  1f
    lea  rcx, [rip + chunk_buf]
    mov  rdx, chunk_buf_size
    mov  r8, r14
    sub  r8, rcx
    sub  rdx, r8
    test rdx, rdx
    jz   wc_overflow
    mov  byte ptr [r14], '/'
    inc  r14
1:
    # </a><br>
    mov  rdi, r14
    lea  rsi, [rip + listing_chunk_p3]
    mov  edx, listing_chunk_p3_len
    call append_literal
    jc   wc_overflow
    mov  r14, rax

wc_done:
    ldr_l rdi, clientfd
    lea  rsi, [rip + chunk_buf]
    mov  rdx, r14
    sub  rdx, rsi
    call write_with_chunk_length
    jmp  wc_epilogue

wc_overflow:
wc_epilogue:
    add  rsp, 8
    pop  r14
    pop  r13
    pop  r12
    pop  rbx
    pop  rbp
    ret


## ─── write_chunk_head ─────────────────────────────────────────────────────────
write_chunk_head:
    push rbp
    push rbx
    push r12
    push r13
    sub  rsp, 8

    mov  rbx, rdi          # filename (past docroot)
    mov  r12, rsi          # filename length

    lea  rdi, [rip + chunk_buf]
    lea  rsi, [rip + listing_head_p1]
    mov  edx, listing_head_p1_len
    call append_literal
    mov  r13, rax

    # body_encode filename for <title>
    lea  rcx, [rip + chunk_buf]
    mov  rdx, chunk_buf_size
    sub  rdx, r13
    add  rdx, rcx
    lea  rcx, [rip + chunk_buf]
    mov  rdx, chunk_buf_size
    sub  rdx, r13
    add  rdx, rcx
    # remaining space:
    lea  rcx, [rip + chunk_buf]
    mov  rdx, chunk_buf_size
    mov  r8, r13
    sub r8, rcx
    sub rdx, r8
    sub  r8, rcx
    sub  rdx, r8
    mov  rdi, r13
    mov  rsi, rbx
    mov  rcx, r12
    call body_encode
    jc   wch_overflow
    mov  r13, rax

    # </title><base href="/
    mov  rdi, r13
    lea  rsi, [rip + listing_base_p1]
    mov  edx, listing_base_p1_len
    call append_literal
    jc   wch_overflow
    mov  r13, rax

    # href_encode filename
    lea  rcx, [rip + chunk_buf]
    mov  rdx, chunk_buf_size
    sub  rdx, r13
    add  rdx, rcx
    lea  rcx, [rip + chunk_buf]
    mov  rdx, chunk_buf_size
    mov  r8, r13
    sub r8, rcx
    sub rdx, r8
    sub  r8, rcx
    sub  rdx, r8
    mov  rdi, r13
    mov  rsi, rbx
    mov  rcx, r12
    mov  r8, 1             # allow slash
    call href_encode
    jc   wch_overflow
    mov  r13, rax

    # /">
    mov  rdi, r13
    lea  rsi, [rip + listing_base_p2]
    mov  edx, listing_base_p2_len
    call append_literal
    jc   wch_overflow
    mov  r13, rax

    # </head><body><h1>Index of
    mov  rdi, r13
    lea  rsi, [rip + listing_head_p2]
    mov  edx, listing_head_p2_len
    call append_literal
    jc   wch_overflow
    mov  r13, rax

    # body_encode filename for <h1>
    lea  rcx, [rip + chunk_buf]
    mov  rdx, chunk_buf_size
    mov  r8, r13
    sub r8, rcx
    sub rdx, r8
    sub  r8, rcx
    sub  rdx, r8
    mov  rdi, r13
    mov  rsi, rbx
    mov  rcx, r12
    call body_encode
    jc   wch_overflow
    mov  r13, rax

    # /</h1>
    mov  rdi, r13
    lea  rsi, [rip + listing_head_p3]
    mov  edx, listing_head_p3_len
    call append_literal
    jc   wch_overflow
    mov  r13, rax

    ldr_l rdi, clientfd
    lea  rsi, [rip + chunk_buf]
    mov  rdx, r13
    sub  rdx, rsi
    call write_with_chunk_length

wch_overflow:
wch_epilogue:
    add  rsp, 8
    pop  r13
    pop  r12
    pop  rbx
    pop  rbp
    ret


## ─── dir_listing ──────────────────────────────────────────────────────────────
## input:  rdi=open_fd  rsi=filename  rdx=filename_len
dir_listing:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    sub  rsp, 8

    mov  rbx, rdi          # fd
    mov  r12, rsi          # filename
    mov  r13, rdx          # filename len

    # check ALLOW_DIR_LISTING
    mov  eax, ALLOW_DIR_LISTING
    test eax, eax
    jz   L403

    # skip past docroot
    ldr_l rax, docroot_len
    add  r12, rax
    sub  r13, rax

    # strip trailing slash
    test r13, r13
    jz   Lno_strip
    lea  rcx, [r12 + r13 - 1]
    movzx eax, byte ptr [rcx]
    cmp  al, '/'
    jne  Lno_strip
    dec  r13

Lno_strip:
    # write HTTP header
    ldr_l rdi, clientfd
    lea  rsi, [rip + dir_header]
    mov  edx, dir_header_len
    call write_all

    # write HTML head chunk
    mov  rdi, r12
    mov  rsi, r13
    call write_chunk_head

    # getdirentries64 loop — allocate 8208 bytes on stack (8192 buf + 8 basep + align)
    mov  r14, 8192
    sub  rsp, r14

gde_loop:
    mov  rax, SYS_getdents64
    mov  rdi, rbx
    mov  rsi, rsp
    mov  edx, 8192
    syscall
    jc   gde_err
    test rax, rax
    jz   gde_done

    mov  rbp, rsp            # current dirent ptr
    lea  r9, [rsp + rax]     # end of valid data

gde_entry:
    cmp  rbp, r9
    jae  gde_loop

    lea  rdi, [rbp + OFF_D_NAME]
    movzx esi, word ptr [rbp + OFF_D_NAMLEN]
    movzx edx, byte ptr [rbp + OFF_D_TYPE]
    call write_chunk

    movzx eax, word ptr [rbp + OFF_D_RECLEN]
    add  rbp, rax
    jmp  gde_entry

gde_err:
    mov  r14, rax
    mov  rax, SYS_close
    mov  rdi, rbx
    syscall
    mov  rax, SYS_exit
    mov  rdi, r14
    syscall

gde_done:
    add  rsp, 8208

    # write tail chunk
    ldr_l rdi, clientfd
    lea  rsi, [rip + listing_tail]
    mov  edx, listing_tail_len
    call write_with_chunk_length

    # write 0\r\n\r\n
    ldr_l rdi, clientfd
    lea  rsi, [rip + content_end]
    mov  edx, content_end_len
    call write_all

    # close dir fd
    mov  rax, SYS_close
    mov  rdi, rbx
    syscall

    add  rsp, 8
    pop  r14
    pop  r13
    pop  r12
    pop  rbx
    pop  rbp
    jmp  child_end

L403:
    mov  rdi, 403
    xor  rsi, rsi
    jmp  reply_status
