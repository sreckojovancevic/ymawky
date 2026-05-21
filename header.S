#include "defs.S"

### header.S -- x86-64 macOS translation

.global handle_fs_error
.global build_header
.global reply_status
.global header_buf

.data
header_200: .ascii "HTTP/1.1 200 OK"
.equ header_200_len, . - header_200
header_201: .ascii "HTTP/1.1 201 Created"
.equ header_201_len, . - header_201
header_204: .ascii "HTTP/1.1 204 No Content"
.equ header_204_len, . - header_204
header_206: .ascii "HTTP/1.1 206 Partial Content"
.equ header_206_len, . - header_206
header_400: .ascii "HTTP/1.1 400 Bad Request"
.equ header_400_len, . - header_400
header_403: .ascii "HTTP/1.1 403 Forbidden"
.equ header_403_len, . - header_403
header_404: .ascii "HTTP/1.1 404 Not Found"
.equ header_404_len, . - header_404
header_408: .ascii "HTTP/1.1 408 Request Timeout"
.equ header_408_len, . - header_408
header_409: .ascii "HTTP/1.1 409 Conflict"
.equ header_409_len, . - header_409
header_411: .ascii "HTTP/1.1 411 Length Required"
.equ header_411_len, . - header_411
header_413: .ascii "HTTP/1.1 413 Content Too Large"
.equ header_413_len, . - header_413
header_414: .ascii "HTTP/1.1 414 URI Too Long"
.equ header_414_len, . - header_414
header_416: .ascii "HTTP/1.1 416 Range Not Satisfiable"
.equ header_416_len, . - header_416
header_418: .ascii "HTTP/1.1 418 I'm a teapot"
.equ header_418_len, . - header_418
header_431: .ascii "HTTP/1.1 431 Request Header Fields Too Large"
.equ header_431_len, . - header_431
header_500: .ascii "HTTP/1.1 500 Internal Server Error"
.equ header_500_len, . - header_500
header_501: .ascii "HTTP/1.1 501 Not Implemented"
.equ header_501_len, . - header_501
header_503: .ascii "HTTP/1.1 503 Service Unavailable"
.equ header_503_len, . - header_503
header_505: .ascii "HTTP/1.1 505 HTTP Version Not Supported"
.equ header_505_len, . - header_505
header_507: .ascii "HTTP/1.1 507 Insufficient Storage"
.equ header_507_len, . - header_507

header_content_length: .ascii "\r\nContent-Length: "
.equ header_content_length_len, . - header_content_length
header_content_type: .ascii "\r\nContent-Type: "
.equ header_content_type_len, . - header_content_type
header_content_range: .ascii "\r\nContent-Range: bytes "
.equ header_content_range_len, . - header_content_range
header_tail:
    .ascii "\r\nConnection: close\r\nAllow: GET, HEAD, OPTIONS, DELETE, PUT\r\nAccept-Ranges: bytes\r\nServer: ymawky\r\n\r\n"
.equ header_tail_len, . - header_tail

err_dir: .ascii ERR_DIR
.equ err_dir_len, . - err_dir
err_ext: .ascii ".html"
.equ err_ext_len, . - err_ext

arrows_out: .asciz "\n\n>>>\n"
.equ arrows_out_len, . - arrows_out

.balign 8
## status_table: 24 bytes per entry {status(8), str_ptr(8), len(8)}, ends with 0
status_table:
    .quad 200, header_200, header_200_len
    .quad 201, header_201, header_201_len
    .quad 204, header_204, header_204_len
    .quad 206, header_206, header_206_len
    .quad 400, header_400, header_400_len
    .quad 403, header_403, header_403_len
    .quad 404, header_404, header_404_len
    .quad 408, header_408, header_408_len
    .quad 409, header_409, header_409_len
    .quad 411, header_411, header_411_len
    .quad 413, header_413, header_413_len
    .quad 414, header_414, header_414_len
    .quad 416, header_416, header_416_len
    .quad 418, header_418, header_418_len
    .quad 431, header_431, header_431_len
    .quad 500, header_500, header_500_len
    .quad 501, header_501, header_501_len
    .quad 503, header_503, header_503_len
    .quad 505, header_505, header_505_len
    .quad 507, header_507, header_507_len
    .quad 0

.bss
.equ err_page_buf_size, 64
.balign 8
err_page_buf: .skip err_page_buf_size
.balign 8
.equ header_buf_size, RESPONSE_HEADER_SIZE
header_buf: .skip header_buf_size

.text
.balign 16

## ─── find_http_code ───────────────────────────────────────────────────────────
## input:  rdi=status_code
## output: rsi=string ptr, rdx=length (0,0 if not found)
find_http_code:
    lea  rcx, [rip + status_table]
1:
    mov  rax, [rcx]
    test rax, rax
    jz   3f
    cmp  rax, rdi
    je   2f
    add  rcx, 24
    jmp  1b
2:
    mov  rsi, [rcx + 8]
    mov  rdx, [rcx + 16]
    ret
3:
    xor  esi, esi
    xor  edx, edx
    ret


## ─── build_header ─────────────────────────────────────────────────────────────
## Builds an HTTP response header into header_buf.
## input:  rdi=file_length  rsi=start_range  rdx=end_range  rcx=status_code
## output: rax=header_buf ptr, rdx=header_length# CF set on overflow
build_header:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub  rsp, 8

    mov  r12, rdi          # file length
    mov  r13, rsi          # start range
    mov  r14, rdx          # end range
    mov  r15, rcx          # status code

    lea  rbx, [rip + header_buf]
    xor  r9d, r9d          # bytes written to header_buf

    # find the status line
    mov  rdi, r15
    call find_http_code
    test rsi, rsi
    jnz  1f
    # unknown code: fall back to 500
    lea  rsi, [rip + header_500]
    mov  edx, header_500_len
1:
    # memcpy status line
    add  r9, rdx
    cmp  r9, header_buf_size
    jg   Lheader_too_big
    mov  rdi, rbx
    # rsi already set
    # rdx already set
    call memcpy
    mov  rbx, rax          # rbx = header_buf + offset

    # skip Content-Length for 204
    cmp  r15, 204
    je   Lheader_tail

    # "\r\nContent-Length: "
    mov  eax, header_content_length_len
    add  r9, rax
    cmp  r9, header_buf_size
    jg   Lheader_too_big
    mov  rdi, rbx
    lea  rsi, [rip + header_content_length]
    mov  edx, header_content_length_len
    call memcpy
    mov  rbx, rax

    # compute length value
    cmp  r13, -1
    je   1f
    # ranged: end - start + 1
    mov  rax, r14
    sub  rax, r13
    inc  rax
    jmp  2f
1:  mov  rax, r12          # full file
2:
    mov  rdi, rax
    call itoa              # rax=ptr rdx=len
    add  r9, rdx
    cmp  r9, header_buf_size
    jg   Lheader_too_big
    mov  rdi, rbx
    mov  rsi, rax
    mov  rdx, rdx          # len from itoa already in rdx
    call memcpy
    mov  rbx, rax

    # Content-Range for 206
    cmp  r13, -1
    je   Lbh_content_type

    lea  rsi, [rip + header_content_range]
    mov  edx, header_content_range_len
    add  r9, rdx
    cmp  r9, header_buf_size
    jg   Lheader_too_big
    mov  rdi, rbx
    call memcpy
    mov  rbx, rax

    # start range
    mov  rdi, r13
    call itoa
    add  r9, rdx
    cmp  r9, header_buf_size
    jg   Lheader_too_big
    mov  rdi, rbx
    mov  rsi, rax
    call memcpy
    mov  rbx, rax

    # '-'
    inc  r9
    cmp  r9, header_buf_size
    jg   Lheader_too_big
    mov  byte ptr [rbx], '-'
    inc  rbx

    # end range
    mov  rdi, r14
    call itoa
    add  r9, rdx
    cmp  r9, header_buf_size
    jg   Lheader_too_big
    mov  rdi, rbx
    mov  rsi, rax
    call memcpy
    mov  rbx, rax

    # '/'
    inc  r9
    cmp  r9, header_buf_size
    jg   Lheader_too_big
    mov  byte ptr [rbx], '/'
    inc  rbx

    # total file size
    mov  rdi, r12
    call itoa
    add  r9, rdx
    cmp  r9, header_buf_size
    jg   Lheader_too_big
    mov  rdi, rbx
    mov  rsi, rax
    call memcpy
    mov  rbx, rax

Lbh_content_type:
    test r12, r12
    jz   Lheader_tail

    mov  eax, header_content_type_len
    add  r9, rax
    cmp  r9, header_buf_size
    jg   Lheader_too_big
    mov  rdi, rbx
    lea  rsi, [rip + header_content_type]
    mov  edx, header_content_type_len
    call memcpy
    mov  rbx, rax

    ldr_l rdi, filename_str
    ldr_l rsi, filename_len
    call get_filetype      # rax=ptr rdx=len
    add  r9, rdx
    cmp  r9, header_buf_size
    jg   Lheader_too_big
    mov  rdi, rbx
    mov  rsi, rax
    call memcpy
    mov  rbx, rax

Lheader_tail:
    mov  eax, header_tail_len
    add  r9, rax
    cmp  r9, header_buf_size
    jg   Lheader_too_big
    mov  rdi, rbx
    lea  rsi, [rip + header_tail]
    mov  edx, header_tail_len
    call memcpy

    str_l r9, header_len
    lea  rax, [rip + header_buf]
    mov  rdx, r9
    clc
    jmp  Lbh_epilogue

Lheader_too_big:
    xor  eax, eax
    str_l rax, header_len
    jmp  Lbh_err_epilogue

Lbh_epilogue:
    add  rsp, 8
    pop  r15
    pop  r14
    pop  r13
    pop  r12
    pop  rbx
    pop  rbp
    clc
    ret

Lbh_err_epilogue:
    add  rsp, 8
    pop  r15
    pop  r14
    pop  r13
    pop  r12
    pop  rbx
    pop  rbp
    stc
    ret


## ─── reply_status ─────────────────────────────────────────────────────────────
## input:  rdi=http_code  rsi=return_flag (0=branch to child_end, else ret)
## Sends the response header (+ optional error page body) to the client.
reply_status:
    test rsi, rsi
    jz   1f                # skip stack setup if we're going to child_end

    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub  rsp, 8

1:
    mov  r12, rdi          # save http code
    mov  r15, rsi          # save return flag
    mov  r13, -1           # open fd sentinel

    # codes below 400 or above 507 are not errors — just send the header
    cmp  r12, 400
    jb   sc_err
    cmp  r12, 507
    ja   sc_err

    # build error page path: err_dir + itoa(code) + ".html"
    xor  r14d, r14d        # byte counter
    mov  eax, err_page_buf_size

    # bounds check for err_dir
    add  r14, err_dir_len
    cmp  r14, rax
    ja   sc_err

    lea  rdi, [rip + err_page_buf]
    lea  rsi, [rip + err_dir]
    mov  edx, err_dir_len
    call memcpy
    mov  rbx, rax          # rbx = err_page_buf + offset

    # itoa(code)
    mov  rdi, r12
    call itoa              # rax=ptr rdx=len
    add  r14, rdx
    cmp  r14, err_page_buf_size
    ja   sc_err

    mov  rdi, rbx
    mov  rsi, rax
    call memcpy
    mov  rbx, rax

    # ".html"
    add  r14, err_ext_len
    cmp  r14, err_page_buf_size
    ja   sc_err

    mov  rdi, rbx
    lea  rsi, [rip + err_ext]
    mov  edx, err_ext_len
    call memcpy

    # save to filename_str/len for build_header's get_filetype
    lea  rax, [rip + err_page_buf]
    str_l rax, filename_str
    str_l r14, filename_len

    # open(err_page_buf, O_RDONLY | O_NOFOLLOW)
    mov  rax, SYS_open
    lea  rdi, [rip + err_page_buf]
    mov  esi, O_RDONLY
    or   esi, O_NOFOLLOW
    syscall
    jc   sc_err
    mov  r13, rax          # save fd

    mov  rdi, rax
    call stat_fd           # rax=err rdx=mode rcx=size
    test eax, eax
    jnz  sc_err
    cmp  edx, S_IFREG
    jne  sc_err
    test rcx, rcx
    jz   sc_err
    mov  r14, rcx          # save file size

    mov  rdi, r14
    mov  rsi, -1
    mov  rdx, -1
    mov  rcx, r12
    call build_header
    jc   sc_err

    # mmap(NULL, size, PROT_READ, MAP_PRIVATE, fd, 0)
    mov  rax, SYS_mmap
    xor  rdi, rdi
    mov  rsi, r14
    mov  rdx, 1            # PROT_READ
    mov  r10, 2            # MAP_PRIVATE
    mov  r8,  r13
    xor  r9d, r9d
    syscall
    jc   sc_err
    mov  rbp, rax          # rbp = mmap'd ptr

    ldr_l rdi, clientfd
    lea  rsi, [rip + header_buf]
    ldr_l rdx, header_len
    call write_all

    ldr_l rdi, clientfd
    mov  rsi, rbp
    mov  rdx, r14
    call write_all

    mov  rax, SYS_munmap
    mov  rdi, rbp
    mov  rsi, r14
    syscall
    jmp  sc_epilogue

sc_err:
    # send just the header, no body
    mov  rdi, 0
    mov  rsi, -1
    mov  rdx, -1
    mov  rcx, r12
    call build_header

    ldr_l rdi, clientfd
    lea  rsi, [rip + header_buf]
    ldr_l rdx, header_len
    call write_all

sc_epilogue:
    # write \n\n>>>\n to stdout
    mov  rax, SYS_write
    mov  rdi, 1
    lea  rsi, [rip + arrows_out]
    mov  edx, arrows_out_len
    syscall

    # write header to stdout
    mov  rax, SYS_write
    mov  rdi, 1
    lea  rsi, [rip + header_buf]
    ldr_l rdx, header_len
    syscall

    # close error page fd if open
    cmp  r13, -1
    je   1f
    mov  rax, SYS_close
    mov  rdi, r13
    syscall
1:
    test r15, r15
    jz   2f                # return_flag=0 → child_end
    # restore and ret
    add  rsp, 8
    pop  r15
    pop  r14
    pop  r13
    pop  r12
    pop  rbx
    pop  rbp
    ret
2:
    jmp  child_end


## ─── handle_fs_error ──────────────────────────────────────────────────────────
## Route errno to the appropriate HTTP error code.
## input:  rax=errno
handle_fs_error:
    mov  rdi, rax
    cmp  rdi, ENAMETOOLONG
    je L414
    cmp  rdi, EINVAL
    je L400
    cmp  rdi, ELOOP
    je L403
    cmp  rdi, ENOTDIR
    je L404
    cmp  rdi, ENOENT
    je L404
    cmp  rdi, EACCES
    je L403
    cmp  rdi, EPERM
    je L403
    cmp  rdi, EROFS
    je L403
    cmp  rdi, EISDIR
    je L403
    cmp  rdi, EFAULT
    je L500
    cmp  rdi, EBUSY
    je L409
    cmp  rdi, ENOTEMPTY
    je L409
    cmp  rdi, ENOSPC
    je L507
    cmp  rdi, EDQUOT
    je L507
    cmp  rdi, EFBIG
    je L413
    jmp  L500

    L400:  mov rdi, 400
    jmp reply_status
    L403:  mov rdi, 403
    jmp reply_status
    L404:  mov rdi, 404
    jmp reply_status
    L409:  mov rdi, 409
    jmp reply_status
    L413:  mov rdi, 413
    jmp reply_status
    L414:  mov rdi, 414
    jmp reply_status
    L500:  mov rdi, 500
    jmp reply_status
    L507:  mov rdi, 507
    jmp reply_status
