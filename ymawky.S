#include "defs.S"

### ymawky.S -- Linux x86-64 main file
###
### Entry point is _start (no libc, no _main).
### Key Linux differences:
###   - syscall errors: rax = -errno, NOT carry flag
###   - fork() return: rax=0 child, rax=pid parent (same as macOS x86-64)
###   - SIGCHLD = 17 on Linux (not 20)
###   - SOL_SOCKET = 1 on Linux (not 0xFFFF)
###   - SO_REUSEADDR = 2 on Linux (not 4)
###   - SO_RCVTIMEO = 20 on Linux (not 0x1006)
###   - No SO_NOSIGPIPE: ignore SIGPIPE via sigaction instead
###   - No proc_info: replaced with lightweight /proc/self/task count
###   - sigaction struct: {handler, flags, restorer, mask} -- no sa_tramp

.global _start
.global child_end

.data
.balign 8

rcv_timeout:
    .quad RECV_TIMEOUT
    .quad 0

read_timer:
    .quad 0# .long 0# .long 0
    .quad 0# .long 0# .long 0

.balign 4
one: .long 1

## sockaddr_in for Linux: same layout as macOS
addr:
    .byte 0x02, 0x00             # AF_INET = 2 as little-endian uint16
    .byte 0x1f, 0x90             # port 8080 big-endian
    .byte 0x00, 0x00, 0x00, 0x00 # 0.0.0.0
##  .byte 0x7F, 0x00, 0x00, 0x01 # 127.0.0.1
    .byte 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00

get_req:     .ascii "GET "
.equ get_req_len,     . - get_req
put_req:     .ascii "PUT "
.equ put_req_len,     . - put_req
head_req:    .ascii "HEAD "
.equ head_req_len,    . - head_req
options_req: .ascii "OPTIONS "
.equ options_req_len, . - options_req
delete_req:  .ascii "DELETE "
.equ delete_req_len,  . - delete_req
brew_req:    .ascii "BREW "
.equ brew_req_len,    . - brew_req

http_:    .ascii "HTTP/"
.equ http_len,    . - http_
http_1_0: .ascii "HTTP/1.0"
.equ http_1_0_len, . - http_1_0
http_1_1: .ascii "HTTP/1.1"
.equ http_1_1_len, . - http_1_1
host_str: .ascii "Host"
.equ host_str_len, . - host_str

arrows_in:         .ascii "\n\n<<<\n"
.equ arrows_in_len, . - arrows_in
ymawky_connecting: .asciz "ymawky is connecting... "
.equ ymawky_connecting_len, . - ymawky_connecting
ymawky_connected:  .asciz "connected!\n"
.equ ymawky_connected_len, . - ymawky_connected
ymawky_shutdown:   .asciz "ymawky is shutting down :(\n"
.equ ymawky_shutdown_len, . - ymawky_shutdown

## for counting children via /proc/self/task
proc_task: .asciz "/proc/self/task"

.bss
.balign 8
sockfd: .skip 8

.text
.balign 16

## ─── _start ───────────────────────────────────────────────────────────────────
## Linux entry: rsp -> argc, then argv[0], argv[1], ...
_start:
    xor  r15d, r15d        # debug flag

    pop  rdi               # argc
    mov  rsi, rsp          # argv

    cmp  rdi, 1
    jle  skip_argv

    mov  rax, [rsi + 8]    # argv[1]
    movzx eax, byte ptr [rax]
    cmp  al, 'A'
    jl   2f
    mov  r15d, 1
    jmp  skip_argv

2:
    mov  rdi, [rsi + 8]
    call atoi
    jc   fatal_exit

    cmp  rax, 65535
    jg   fatal_exit

    xchg al, ah
    lea  rcx, [rip + addr]
    mov  [rcx + 2], ax

skip_argv:
    mov  rax, SYS_write
    mov  rdi, 1
    lea  rsi, [rip + ymawky_connecting]
    mov  edx, ymawky_connecting_len
    syscall

    # socket(AF_INET, SOCK_STREAM, 0)
    mov  rax, SYS_socket
    mov  edi, 2            # AF_INET
    mov  esi, 1            # SOCK_STREAM
    xor  edx, edx
    syscall
    cmp  rax, -4095
    ja   fatal_exit

    str_l rax, sockfd

    # setsockopt(sockfd, SOL_SOCKET=1, SO_REUSEADDR=2, &one, 4)
    mov  rax, SYS_setsockopt
    ldr_l rdi, sockfd
    mov  esi, 1            # SOL_SOCKET on Linux
    mov  edx, 2            # SO_REUSEADDR on Linux
    lea  r10, [rip + one]
    mov  r8d, 4
    syscall
    cmp  rax, -4095
    ja   exit_label

    # bind(sockfd, &addr, 16)
    mov  rax, SYS_bind
    ldr_l rdi, sockfd
    lea  rsi, [rip + addr]
    mov  edx, 16
    syscall
    cmp  rax, -4095
    ja   exit_label

    # listen(sockfd, 5)
    mov  rax, SYS_listen
    ldr_l rdi, sockfd
    mov  esi, 5
    syscall
    cmp  rax, -4095
    ja   exit_label

    mov  rax, SYS_write
    mov  rdi, 1
    lea  rsi, [rip + ymawky_connected]
    mov  edx, ymawky_connected_len
    syscall

    test r15d, r15d
    jnz  loop

    ## Ignore SIGPIPE (Linux has no SO_NOSIGPIPE socket option)
    ## sigaction(SIGPIPE, {SIG_IGN, SA_RESTART, NULL, 0}, NULL)
    sub  rsp, 32
    mov  qword ptr [rsp],      1   # SIG_IGN
    mov  qword ptr [rsp + 8],  0x10000000 # SA_RESTART
    mov  qword ptr [rsp + 16], 0   # restorer
    mov  qword ptr [rsp + 24], 0   # mask
    mov  rax, SYS_sigaction
    mov  edi, SIGPIPE
    mov  rsi, rsp
    xor  edx, edx
    mov  r10, 8
    syscall
    add  rsp, 32

    ## sigaction(SIGCHLD, {SIG_IGN, SA_NOCLDWAIT, NULL, 0}, NULL)
    sub  rsp, 32
    mov  qword ptr [rsp],      1            # SIG_IGN
    mov  qword ptr [rsp + 8],  SA_NOCLDWAIT # 0x10000 on Linux
    mov  qword ptr [rsp + 16], 0
    mov  qword ptr [rsp + 24], 0
    mov  rax, SYS_sigaction
    mov  edi, SIGCHLD      # 17 on Linux
    mov  rsi, rsp
    xor  edx, edx
    mov  r10, 8
    syscall
    add  rsp, 32
    cmp  rax, -4095
    ja   L500

loop:
    mov  rax, SYS_accept
    ldr_l rdi, sockfd
    xor  esi, esi
    xor  edx, edx
    syscall
    cmp  rax, -4095
    ja   loop              # retry on error (e.g. EINTR)

    str_l rax, clientfd

    test r15d, r15d
    jnz  child

    ## Count children by reading /proc/self/task directory entry count.
    ## Each subdirectory is one thread/child. We open the dir and count
    ## getdents64 entries, excluding "." and "..".
    ## This is simpler and more portable than proc_info.
    mov  rax, SYS_open
    lea  rdi, [rip + proc_task]
    xor  esi, esi          # O_RDONLY
    syscall
    cmp  rax, -4095
    ja   8f                # if /proc unavailable, skip the check
    mov  r14, rax          # save fd

    sub  rsp, 512
    xor  r13d, r13d        # child count

Lcount_loop:
    mov  rax, SYS_getdents64
    mov  rdi, r14
    mov  rsi, rsp
    mov  edx, 512
    syscall
    cmp  rax, -4095
    ja   Lcount_done
    test rax, rax
    jz   Lcount_done

    mov  rbp, rsp
    lea  r9, [rsp + rax]

Lcount_entry:
    cmp  rbp, r9
    jae  Lcount_loop
    # check if name is "." or ".."
    lea  rdi, [rbp + 19]   # d_name
    movzx eax, byte ptr [rdi]
    cmp  al, '.'
    jne  Lcount_it
    movzx eax, byte ptr [rdi + 1]
    test al, al
    jz   Lcount_skip       # "."
    cmp  al, '.'
    jne  Lcount_it
    movzx eax, byte ptr [rdi + 2]
    test al, al
    jz   Lcount_skip       # ".."
Lcount_it:
    inc  r13
Lcount_skip:
    movzx eax, word ptr [rbp + 16] # d_reclen
    add  rbp, rax
    jmp  Lcount_entry

Lcount_done:
    add  rsp, 512
    mov  rax, SYS_close
    mov  rdi, r14
    syscall

    cmp  r13, MAX_PROCS
    jbe  8f

    # 503
    mov  rdi, 503
    mov  esi, 1
    call reply_status
    jmp  2f

8:
    # fork()
    mov  rax, SYS_fork
    syscall
    cmp  rax, -4095
    ja   2f                # fork failed

    test rax, rax
    jz   child             # rax=0 means child

2:
    mov  rax, SYS_close
    ldr_l rdi, clientfd
    syscall
    jmp  loop


## ─── child ────────────────────────────────────────────────────────────────────
child:
    mov  rax, SYS_close
    ldr_l rdi, sockfd
    syscall

    # SO_RCVTIMEO (value 20 on Linux, struct timeval same layout)
    mov  rax, SYS_setsockopt
    ldr_l rdi, clientfd
    mov  esi, 1            # SOL_SOCKET
    mov  edx, 20           # SO_RCVTIMEO
    lea  r10, [rip + rcv_timeout]
    mov  r8d, 16
    syscall
    cmp  rax, -4095
    ja   child_end

    ## Linux has no SO_NOSIGPIPE -- SIGPIPE is already ignored globally above

    # arm SIGALRM timer
    lea  rcx, [rip + read_timer]
    mov  qword ptr [rcx + 16], HEADER_REQ_TIMEOUT_SECS
    mov  rax, SYS_setitimer
    xor  edi, edi
    mov  rsi, rcx
    xor  edx, edx
    syscall

    # sigaction(SIGALRM, {L408, SA_RESETHAND, NULL, 0}, NULL)
    sub  rsp, 32
    lea  rax, [rip + L408]
    mov  qword ptr [rsp], rax
    mov  dword ptr [rsp + 8], 0x80000000  # SA_RESETHAND
    mov  qword ptr [rsp + 16], 0
    mov  qword ptr [rsp + 24], 0
    mov  rax, SYS_sigaction
    mov  edi, SIGALRM
    mov  rsi, rsp
    xor  edx, edx
    mov  r10, 8
    syscall
    add  rsp, 32
    cmp  rax, -4095
    ja   L500

    xor  r13d, r13d        # total bytes read

read_loop:
    mov  rax, SYS_read
    ldr_l rdi, clientfd
    lea  rsi, [rip + buf]
    add  rsi, r13
    mov  edx, BUF_SIZE
    sub  rdx, r13
    syscall

    cmp  rax, -4095
    ja   read_failed

    mov  r12, rax
    add  r13, rax

    lea  rdi, [rip + buf]
    mov  rsi, r13
    call parse_header_end
    test rsi, rsi
    jz   Lno_header

    mov  r15, rsi           # r15 = header_end (r11 is clobbered by syscall on Linux!)
    mov  r10, r13
    str_l r10, header_len
    jmp  Lheader_found_break

Lno_header:
    test r12, r12
    jnz  1f
    test r13, r13
    jz   child_end
    jmp  L400

1:
    cmp  r13, BUF_SIZE
    jge  L431
    jmp  read_loop

read_failed:
    neg  rax               # positive errno
    cmp  eax, EINTR
    je read_loop
    cmp  eax, ECONNRESET
    je child_end
    cmp  eax, ETIMEDOUT
    je child_end
    cmp  eax, ECONNABORTED
    je child_end
    cmp  eax, EPIPE
    je child_end
    cmp  eax, ENETDOWN
    je child_end
    cmp  eax, ENETUNREACH
    je child_end
    cmp  eax, ENETRESET
    je child_end
    cmp  eax, EHOSTDOWN
    je child_end
    cmp  eax, EHOSTUNREACH
    je child_end
    jmp  L500

Lheader_found_break:
    # disarm timer
    lea  rcx, [rip + read_timer]
    mov  qword ptr [rcx + 16], 0
    mov  rax, SYS_setitimer
    xor  edi, edi
    mov  rsi, rcx
    xor  edx, edx
    syscall

    lea  rcx, [rip + buf]
    mov  byte ptr [rcx + r10], 0

    mov  rax, SYS_write
    mov  edi, 1
    lea  rsi, [rip + arrows_in]
    mov  edx, arrows_in_len
    syscall

    mov  rax, SYS_write
    mov  edi, 1
    lea  rsi, [rip + buf]
    mov  rdx, r15
    syscall

    lea  rdi, [rip + buf]
    mov  rsi, r15
    call verify_http_version
    # r15 still = header_end (not clobbered by verify_http_version call; r15 is callee-saved)

    # method dispatch
    lea  rdi, [rip + buf]
    lea  rsi, [rip + get_req]
    mov  edx, get_req_len
    call streqn
    cmp  eax, 1
    je Lget_method

    lea  rdi, [rip + buf]
    lea  rsi, [rip + head_req]
    mov  edx, head_req_len
    call streqn
    cmp  eax, 1
    je Lhead_method

    lea  rdi, [rip + buf]
    lea  rsi, [rip + options_req]
    mov  edx, options_req_len
    call streqn
    cmp  eax, 1
    je Loptions_method

    lea  rdi, [rip + buf]
    lea  rsi, [rip + delete_req]
    mov  edx, delete_req_len
    call streqn
    cmp  eax, 1
    je Ldelete_method

    lea  rdi, [rip + buf]
    lea  rsi, [rip + put_req]
    mov  edx, put_req_len
    call streqn
    cmp  eax, 1
    je Lput_method

    lea  rdi, [rip + buf]
    lea  rsi, [rip + brew_req]
    mov  edx, brew_req_len
    call streqn
    cmp  eax, 1
    je L418

    jmp  L501

    Lget_method:     lea rdi,[rip+buf]
    mov rsi,r15
    jmp get
    Lput_method:     lea rdi,[rip+buf]
    mov rsi,r15
    mov rdx,r10
    jmp put
Lhead_method:    jmp head
Loptions_method: jmp options
Ldelete_method:  jmp delete


## ─── child_end ────────────────────────────────────────────────────────────────
child_end:
    mov  rax, SYS_close
    ldr_l rdi, clientfd
    syscall

    ldr_l rdi, file_des
    cmp  rdi, -1
    je   1f
    mov  rax, SYS_close
    syscall
1:
    mov  rax, SYS_exit
    xor  edi, edi
    syscall


exit_label:
    mov  rax, SYS_write
    mov  edi, 1
    lea  rsi, [rip + ymawky_shutdown]
    mov  edx, ymawky_shutdown_len
    syscall

    mov  rax, SYS_shutdown
    ldr_l rdi, sockfd
    mov  esi, 2
    syscall

    mov  rax, SYS_close
    ldr_l rdi, sockfd
    syscall

fatal_exit:
    mov  rax, SYS_exit
    mov  edi, 1
    syscall


## ─── verify_http_version ──────────────────────────────────────────────────────
verify_http_version:
    push rbp
    push rbx
    push r12
    push r13
    mov  rbx, rdi
    mov r12, rsi
    xor r13d, r13d

1:
    movzx eax, byte ptr [rbx + r13]
    cmp  al, 0x0D
    je 3f
2:
    inc  r13
    cmp r13,r12
    jge L400
    jmp 1b
3:
    inc  r13
    cmp r13,r12
    jge L400
    movzx eax, byte ptr [rbx + r13]
    cmp  al, 0x0A
    jne 2b
    cmp  r13, 9
    jl L400
    lea  r9, [r13 - 9]

    lea  rdi, [rbx + r9]
    lea rsi,[rip+http_1_1]
    mov edx,http_1_1_len
    call streqn
    cmp eax,1
    je Lvh_http11

    lea  rdi, [rbx + r9]
    lea rsi,[rip+http_1_0]
    mov edx,http_1_0_len
    call streqn
    cmp eax,1
    je Lvh_http10

    lea  rdi, [rbx + r9]
    lea rsi,[rip+http_]
    mov edx,http_len
    call streqn
    cmp eax,1
    je L505

    jmp  L400

Lvh_http11:
    mov  rdi,rbx
    mov rsi,r12
    lea  rdx,[rip+host_str]
    mov ecx,host_str_len
    call get_header_field
    jc L400
    jmp vh_epilogue

Lvh_http10:
vh_epilogue:
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

    L400:  mov rdi,400
    xor rsi,rsi
    jmp reply_status
    L408:  mov rdi,408
    xor rsi,rsi
    jmp reply_status
    L418:  mov rdi,418
    xor rsi,rsi
    jmp reply_status
    L431:  mov rdi,431
    xor rsi,rsi
    jmp reply_status
    L500:  mov rdi,500
    xor rsi,rsi
    jmp reply_status
    L501:  mov rdi,501
    xor rsi,rsi
    jmp reply_status
    L505:  mov rdi,505
    xor rsi,rsi
    jmp reply_status
