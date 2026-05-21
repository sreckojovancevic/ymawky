#include "defs.S"

### parse.S -- x86-64 macOS translation
### Register mapping for preserved regs (callee-saved on x86-64 System V):
###   rbx, rbp, r12, r13, r14, r15  (mirrors ARM64's x19-x28 callee-saved)

.global parse_header_end
.global parse_range
.global parse_content_length
.global make_tmp_file
.global do_path_checks
.global get_header_field

.equ filename_buf_size,     4096
.equ filename_buf_tmp_size, (filename_buf_size + 64)

.data
header_end: .ascii "\r\n\r\n"
.equ header_end_len, . - header_end

content_len_match_str: .ascii "content-length"
.equ content_len_match_len, 14

range_match_str: .ascii "range"
.equ range_match_len, 5

bytes_match_str: .ascii "bytes"
.equ bytes_match_len, 5

www_prefix: .ascii DEFAULT_DIR
.equ www_prefix_len, . - www_prefix

default_file: .ascii DEFAULT_FILE
.equ default_file_len, . - default_file

tmp_prefix: .ascii DEFAULT_DIR
            .ascii ".ymawky_tmp_"
.equ tmp_prefix_len, . - tmp_prefix
.balign 8
tmp_prefix_len_val: .quad tmp_prefix_len

.bss
filename_buf:     .skip filename_buf_size + 1
.balign 8
filename_buf_tmp: .skip filename_buf_tmp_size + 1
.balign 8
range_buf:        .skip 19
.balign 8

.text
.balign 16

## ─── make_tmp_file ────────────────────────────────────────────────────────────
## Create temp filename: DEFAULT_DIR + ".ymawky_tmp_" + pid
## output: rax=string ptr, rdx=length# CF set on error
make_tmp_file:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    sub  rsp, 8            # align

    xor  r13d, r13d        # byte counter
    mov  r14d, filename_buf_tmp_size

    # counter += prefix_len, bounds check
    mov  eax, tmp_prefix_len
    add  r13, rax
    cmp  r13, r14
    ja   mtf_err

    # memcpy(filename_buf_tmp, tmp_prefix, tmp_prefix_len)
    lea  rdi, [rip + filename_buf_tmp]
    lea  rsi, [rip + tmp_prefix]
    mov  rdx, tmp_prefix_len
    call memcpy
    mov  rbx, rax          # rbx = filename_buf_tmp + offset

    # getpid()
    mov  rax, SYS_getpid
    syscall
    mov  rdi, rax

    # itoa(pid) → rax=ptr rdx=len
    call itoa
    mov  r12, rdx          # save length

    # bounds check
    add  r13, r12
    cmp  r13, r14
    ja   mtf_err

    # memcpy pid string into buf
    mov  rdi, rbx
    mov  rsi, rax          # string from itoa
    mov  rdx, r12
    call memcpy
    mov  rbx, rax          # advance pointer

    # +1 for NULL terminator, bounds check
    inc  r13
    cmp  r13, r14
    ja   mtf_err
    mov  byte ptr [rbx], 0  # null-terminate (rax already points past end)

    # return filename_buf_tmp, length = r13 - 1 (exclude NULL byte)
    lea  rax, [rip + filename_buf_tmp]
    lea  rdx, [r13 - 1]
    clc
    jmp  mtf_epilogue

mtf_err:
    xor  eax, eax
    xor  edx, edx
    jmp  mtf_err_epilogue

mtf_epilogue:
    add  rsp, 8
    pop  r14
    pop  r13
    pop  r12
    pop  rbx
    pop  rbp
    clc
    ret

mtf_err_epilogue:
    add  rsp, 8
    pop  r14
    pop  r13
    pop  r12
    pop  rbx
    pop  rbp
    stc
    ret


## ─── get_header_field ─────────────────────────────────────────────────────────
## Find a header field in an HTTP header.
## input:  rdi=headers  rsi=length  rdx=field_string  rcx=field_len
## output: rax=ptr to content start, rdx=remaining length# CF set if not found
get_header_field:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub  rsp, 8

    mov  rbx, rdi          # headers base
    mov  r12, rsi          # total length
    xor  r13d, r13d        # index
    mov  r14, rdx          # field string
    mov  r15, rcx          # field length

ghf_scan:
    cmp  r13, r12
    jge  ghf_not_found

    movzx eax, byte ptr [rbx + r13]
    cmp  al, 0x0D          # \r
    jne  ghf_scan_again

    inc  r13
    cmp  r13, r12
    jge  ghf_not_found

    movzx eax, byte ptr [rbx + r13]
    cmp  al, 0x0A          # \n
    jne  ghf_scan          # lone \r, keep going

    # we're at \r\n, next line starts at r13+1
    inc  r13
    cmp  r13, r12
    jge  ghf_not_found

    # lines can't begin with whitespace (folded headers)
    movzx eax, byte ptr [rbx + r13]
    cmp  al, ' '
    je   L400
    cmp  al, 0x09          # \t
    je   L400

    # when (length - index) < field_len, no match possible
    mov  rax, r12
    sub  rax, r13
    cmp  rax, r15
    jl   ghf_not_found

    lea  rdi, [rbx + r13]
    mov  rsi, r14
    mov  rdx, r15
    call streqn_i
    test eax, eax
    jz   ghf_scan_again

    # match! advance past the field name
    add  r13, r15
    cmp  r13, r12
    jge  L400

    movzx eax, byte ptr [rbx + r13]
    cmp  al, ':'
    jne  L400

ghf_skip_ws:
    inc  r13
    cmp  r13, r12
    jge  L400
    movzx eax, byte ptr [rbx + r13]
    cmp  al, ' '
    je   ghf_skip_ws
    cmp  al, 0x09
    je   ghf_skip_ws

    # return pointer and remaining length
    lea  rax, [rbx + r13]
    mov  rdx, r12
    sub  rdx, r13
    clc
    jmp  ghf_epilogue

ghf_scan_again:
    inc  r13
    jmp  ghf_scan

ghf_not_found:
    xor  eax, eax
    xor  edx, edx
    jmp  ghf_err_epilogue

ghf_epilogue:
    add  rsp, 8
    pop  r15
    pop  r14
    pop  r13
    pop  r12
    pop  rbx
    pop  rbp
    clc
    ret

ghf_err_epilogue:
    add  rsp, 8
    pop  r15
    pop  r14
    pop  r13
    pop  r12
    pop  rbx
    pop  rbp
    stc
    ret


## ─── parse_range ──────────────────────────────────────────────────────────────
## input:  rdi=headers  rsi=length
## output: rax=start (-1 if suffix/none), rdx=end (-1 if open/none)# CF on error
parse_range:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub  rsp, 8

    mov  rbx, rdi          # headers
    mov  r12, rsi          # length


    # get_header_field(headers, len, "range", 5)
    mov  rdi, rbx
    mov  rsi, r12
    lea  rdx, [rip + range_match_str]
    mov  rcx, range_match_len
    call get_header_field
    jc   pr_no_range

    mov  r13, rax          # ptr to field content
    mov  r14, rdx          # remaining length

    # check "bytes" prefix
    mov  rax, bytes_match_len
    cmp  rax, r14
    jge  pr_no_range
    mov  r15, rax          # r15 = offset after "bytes"

    mov  rdi, r13
    lea  rsi, [rip + bytes_match_str]
    mov  rdx, bytes_match_len
    call streqn_i
    test eax, eax
    jz   pr_no_range

    movzx eax, byte ptr [r13 + r15]
    cmp  al, '='
    jne  pr_no_range
    inc  r15

    cmp  r15, r14
    jge  pr_no_range

    # parse start range into range_buf
    lea  r9, [rip + range_buf]
    xor  r8d, r8d          # buf index

pr_get_start_range:
    movzx eax, byte ptr [r13 + r15]
    cmp  al, '-'
    je   Lpr_start_next
    cmp  al, '0'
    jl   pr_no_range
    cmp  al, '9'
    jg   pr_no_range

    mov  [r9 + r8], al
    inc  r8
    cmp  r8, 19
    jge  pr_no_range
    inc  r15
    cmp  r15, r14
    jge  pr_no_range
    jmp  pr_get_start_range

Lpr_start_next:
    test r8, r8
    jz   1f
    mov  rdi, r9
    mov  rsi, r8
    call atoi_n
    jc   pr_no_range
    mov  r12, rax          # r12 = start range
    jmp  pr_got_start
1:  mov  r12, -1           # suffix: start = -1
pr_got_start:
    xor  r8d, r8d          # reset buf index

pr_get_end_range:
    inc  r15
    cmp  r15, r14
    jge  pr_no_range
    movzx eax, byte ptr [r13 + r15]
    cmp  al, 0x0D          # \r
    je   Lpr_end_next
    cmp  al, '0'
    jl   pr_no_range
    cmp  al, '9'
    jg   pr_no_range

    mov  [r9 + r8], al
    inc  r8
    cmp  r8, 19
    jge  pr_no_range
    jmp  pr_get_end_range

Lpr_end_next:
    test r8, r8
    jz   1f
    mov  rdi, r9
    mov  rsi, r8
    call atoi_n
    jc   pr_no_range
    mov  r11, rax          # r11 = end range
    jmp  pr_got_range
1:  mov  r11, -1
pr_got_range:
    # both -1 is invalid
    cmp  r12, -1
    jne  1f
    cmp  r11, -1
    je   pr_no_range
1:
    # skip comparison if either is -1
    cmp  r12, -1
    je   2f
    cmp  r11, -1
    je   2f
    cmp  r12, r11
    jg   pr_no_range

2:
    mov  rax, r12
    mov  rdx, r11
    clc
    jmp  pr_epilogue

pr_no_range:
    xor  eax, eax
    xor  edx, edx
    add  rsp, 8
    pop  r15
    pop  r14
    pop  r13
    pop  r12
    pop  rbx
    pop  rbp
    stc               ## set CF AFTER stack cleanup (add clears CF!)
    ret

pr_epilogue:
    add  rsp, 8
    pop  r15
    pop  r14
    pop  r13
    pop  r12
    pop  rbx
    pop  rbp
    clc               ## clear CF for success (add may have set it)
    ret


## ─── parse_content_length ─────────────────────────────────────────────────────
## input:  rdi=headers  rsi=length
## output: rax=content-length integer# CF set on error (rax=0 not found, 1=bad, 2=too large)
parse_content_length:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    sub  rsp, 8

    mov  rbx, rdi          # headers
    mov  r12, rsi          # length
    xor  r13d, r13d        # index
    mov  r14, -1           # sentinel

    # get Content-Length field
    lea  rdx, [rip + content_len_match_str]
    mov  rcx, content_len_match_len
    call get_header_field
    jc   pcl_err

    mov  rbx, rax          # ptr to content
    mov  r12, rdx          # remaining length

    # check for duplicate Content-Length (would be after this one)
    mov  rdi, rbx
    mov  rsi, r12
    lea  rdx, [rip + content_len_match_str]
    mov  rcx, content_len_match_len
    call get_header_field
    jnc  pcl_malformed     # found a second one = malformed

    # skip leading zeroes
Lskip_leading_zeroes:
    movzx eax, byte ptr [rbx + r13]
    cmp  al, '0'
    jne  1f

    lea  rcx, [r13 + 1]
    cmp  rcx, r12
    jge  1f

    movzx ecx, byte ptr [rbx + rcx]
    cmp  cl, '0'
    jl   1f
    cmp  cl, '9'
    jg   1f

    inc  r13
    jmp  Lskip_leading_zeroes

1:
    mov  rax, r13          # start of actual digits
    xor  ecx, ecx         # digit count

Lget_cl_len:
    movzx edx, byte ptr [rbx + rax]
    cmp  dl, '0'
    jl   Lgot_cl_len
    cmp  dl, '9'
    jg   Lgot_cl_len
    inc  ecx
    inc  rax
    cmp  rax, r12
    jge  pcl_done
    jmp  Lget_cl_len

Lgot_cl_len:
    test ecx, ecx
    jz   pcl_malformed
    cmp  dl, 0x0D          # must end with \r
    jne  pcl_malformed
    cmp  rax, r12
    jge  pcl_malformed
    cmp  ecx, 18
    jge  pcl_body_too_large

    # atoi_n(rbx+r13, count)
    lea  rdi, [rbx + r13]
    mov  esi, ecx
    call atoi_n
    jc   pcl_malformed

    mov  r8, MAX_BODY_SIZE
    cmp  rax, r8
    ja   pcl_body_too_large

    mov  r14, rax

pcl_done:
    cmp  r14, -1
    je   pcl_err
    mov  rax, r14
    clc
    jmp  pcl_epilogue

pcl_body_too_large:
    mov  eax, 2
    stc
    jmp  pcl_epilogue

pcl_malformed:
    mov  eax, 1
    stc
    jmp  pcl_epilogue

pcl_err:
    xor  eax, eax
    jmp  pcl_err_epilogue

pcl_epilogue:
    add  rsp, 8
    pop  r14
    pop  r13
    pop  r12
    pop  rbx
    pop  rbp
    clc
    ret

pcl_err_epilogue:
    add  rsp, 8
    pop  r14
    pop  r13
    pop  r12
    pop  rbx
    pop  rbp
    stc
    ret


## ─── parse_path (internal) ────────────────────────────────────────────────────
## Extracts the request path, prepends docroot, normalises slashes.
## input:  rdi=header  rsi=length  rdx=use_default_file (bool)
## output: rax=filename_buf ptr, rdx=length# CF set on error
parse_path:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub  rsp, 8

    mov  r12, rsi          # header length
    mov  r13d, edx         # use_default_file bool
    mov  rbx, rdi          # header ptr

    # store docroot_len in .bss
    mov  eax, www_prefix_len
    str_l rax, docroot_len

    cmp  r12, 16
    jl   L400

    xor  r14d, r14d        # byte counter in first 16
    xor  ecx, ecx          # previous byte

Lstrchr_loop:
    movzx edx, byte ptr [rbx]
    cmp  dl, '/'
    je   Lchar_found
    cmp  dl, '*'
    je   Lchar_found

    cmp  r14, 16
    je   Lno_match

    test dl, dl
    jz   Lno_match

    inc  rbx
    inc  r14
    mov  ecx, edx
    jmp  Lstrchr_loop

Lchar_found:
    cmp  cl, ' '
    jne  Lno_match

    inc  r14
    cmp  r14, r12
    ja   Lno_match

    cmp  dl, '*'
    je   Lasterisk

    inc  rbx               # skip '/'

    # copy www_prefix into filename_buf
    lea  rdi, [rip + filename_buf]
    lea  rsi, [rip + www_prefix]
    mov  rdx, www_prefix_len
    call memcpy            # rdi now points past the prefix

    # rax = ptr past prefix, which is also filename_buf + www_prefix_len
    # we track the write ptr in r15 and an index relative to filename_buf in r9
    lea  r15, [rip + filename_buf]
    mov  r9d, www_prefix_len  # write index into filename_buf
    xor  r10d, r10d        # header read index
    mov  r11d, 1           # last_was_slash = 1

Lfilename_loop:
    cmp  r9, filename_buf_size
    jge  L414

    movzx edx, byte ptr [rbx + r10]
    test dl, dl
    jz   Lno_match
    cmp  dl, ' '
    je   Lfilename_done
    cmp  dl, 0x0D
    je   Lno_match
    cmp  dl, 0x0A
    je   Lno_match
    cmp  dl, '/'
    je   Lslash
    mov  r11d, 0

1:
    mov  [r15 + r9], dl
    inc  r9
    inc  r10
    inc  r14

2:
    cmp  r14, r12
    ja   Lno_match
    jmp  Lfilename_loop

Lslash:
    test r11d, r11d
    jz   3f
    # last was slash, skip this one
    mov  r11d, 1
    inc  r10
    inc  r14
    jmp  2b
3:
    mov  r11d, 1
    jmp  1b

Lfilename_done:
    mov  eax, www_prefix_len
    cmp  r9d, eax
    je   Lempty_filename

    mov  byte ptr [r15 + r9], 0
    lea  rax, [rip + filename_buf]
    mov  rdx, r9
    clc
    jmp  Lparse_return

Lempty_filename:
    test r13d, r13d
    jz   Lno_default_file

    # append default_file after www_prefix
    lea  rdi, [rip + filename_buf + www_prefix_len]
    lea  rsi, [rip + default_file]
    mov  rdx, default_file_len
    call memcpy
    mov  byte ptr [rax], 0

    lea  rax, [rip + filename_buf]
    mov  edx, www_prefix_len + default_file_len
    clc
    jmp  Lparse_return

Lno_default_file:
    lea  rax, [rip + filename_buf]
    mov  edx, www_prefix_len
    clc
    jmp  Lparse_return

Lasterisk:
    inc  r14
    cmp  r14, r12
    ja   L400

    movzx ecx, byte ptr [rbx + 1]
    cmp  cl, ' '
    jne  L400

    lea  rdi, [rip + filename_buf]
    mov  [rdi], dl         # store '*'
    mov  byte ptr [rdi + 1], 0

    lea  rax, [rip + filename_buf]
    mov  edx, 1
    clc
    jmp  Lparse_return

Lno_match:
    xor  eax, eax
    xor  edx, edx
    jmp  Lparse_err_return

Lparse_return:
    add  rsp, 8
    pop  r15
    pop  r14
    pop  r13
    pop  r12
    pop  rbx
    pop  rbp
    clc
    ret

Lparse_err_return:
    add  rsp, 8
    pop  r15
    pop  r14
    pop  r13
    pop  r12
    pop  rbx
    pop  rbp
    stc
    ret


## ─── parse_header_end ─────────────────────────────────────────────────────────
## Find \r\n\r\n in buffer.
## input:  rdi=buf  rsi=length
## output: rsi=index of first byte after \r\n\r\n (0 if not found)
parse_header_end:
    lea  rdx, [rip + header_end]
    xor  r8d, r8d          # string index
    xor  r9d, r9d          # pattern index

Lheader_end_loop:
    cmp  r8, rsi
    jge  Lno_end_found

    movzx eax, byte ptr [rdi + r8]
    movzx ecx, byte ptr [rdx + r9]

    cmp  al, cl
    je   Lcorrect_char

    # mismatch
    xor  r9d, r9d
    cmp  al, 0x0D          # \r starts new candidate
    jne  2f
    mov  r9d, 1
2:
    inc  r8
    jmp  Lheader_end_loop

Lcorrect_char:
    inc  r9
    cmp  r9, 4             # length of \r\n\r\n
    jge  Lend_found
    inc  r8
    jmp  Lheader_end_loop

Lend_found:
    lea  rsi, [r8 + 1]
    ret

Lno_end_found:
    xor  esi, esi
    ret


## ─── do_path_checks ───────────────────────────────────────────────────────────
## Parse path, URL-decode, safety/traversal check.
## input:  rdi=use_default_file bool
## output: nothing# jumps to error handler on failure
do_path_checks:
    push rbp
    push rbx
    push r14
    sub  rsp, 8

    mov  r14d, edi         # save bool

    mov  rdx, r14
    adr_l rdi, buf
    ldr_l rsi, header_len
    call parse_path
    jc   L400

    # decode_url(rax, rdx)
    mov  rdi, rax
    mov  rsi, rdx
    call decode_url
    test rax, rax
    jz   L400

    str_l rax, filename_str
    str_l rdx, filename_len

    mov  rdi, rax
    mov  rsi, rdx
    call check_path_safety
    test eax, eax
    jz   L400

    ldr_l rdi, filename_str
    ldr_l rsi, filename_len
    call check_path_traversal
    test eax, eax
    jz   L400

    # check filename doesn't start with tmp_prefix
    ldr_l rax, filename_len
    ldr_l rcx, tmp_prefix_len_val
    cmp  rax, rcx
    jl   2f

    ldr_l rdi, filename_str
    lea  rsi, [rip + tmp_prefix]
    ldr_l rdx, tmp_prefix_len_val
    mov  rcx, rdx
    call streqn_i
    test eax, eax
    jnz  L403

2:
    add  rsp, 8
    pop  r14
    pop  rbx
    pop  rbp
    ret

## ─── trampolines ──────────────────────────────────────────────────────────────
L400:
    mov  rdi, 400
    xor  rsi, rsi
    jmp  reply_status
L403:
    mov  rdi, 403
    xor  rsi, rsi
    jmp  reply_status
L414:
    mov  rdi, 414
    xor  rsi, rsi
    jmp  reply_status
L500:
    mov  rdi, 500
    xor  rsi, rsi
    jmp  reply_status

.data
