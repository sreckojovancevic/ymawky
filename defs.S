.intel_syntax noprefix
#include "config.S"


### defs.S -- Linux x86-64 version
###
### Key differences from macOS x86-64:
###   - No 0x2000000 base on syscall numbers
###   - syscall errors: rax = -errno (not carry flag)
###     Use:  cmp rax, -4095 / ja Lerror   to detect errors
###           neg rax  to get the positive errno value
###   - stat struct offsets differ (st_mode @24, st_size @48)
###   - sigaction struct has no sa_tramp
###   - No proc_info, no getdirentries64, no renameatx_np, no O_NOFOLLOW_ANY
###   - Entry point is _start, not _main
###   - atoi implemented locally (no libc)

## ── helper macros ─────────────────────────────────────────────────────────────

.macro adr_l reg, sym
    lea \reg, [\sym + rip]
.endm

.macro ldr_l reg, sym
    mov \reg, qword ptr [\sym + rip]
.endm

.macro str_l src, sym
    mov qword ptr [\sym + rip], \src
.endm

## Linux syscall error check macro
## After a syscall, check if rax is a valid negative (error).
## Usage:  syscall_error Lerror_label
.macro syscall_error lbl
    cmp  rax, -4095
    ja   \lbl
.endm

## cb cond r1 r2 label -- compare and branch
.macro cb cond, r1, r2, lbl
    cmp \r1, \r2
    j\cond \lbl
.endm

## ── Linux x86-64 syscall numbers ─────────────────────────────────────────────
.equ SYS_read,        0
.equ SYS_write,       1
.equ SYS_open,        2
.equ SYS_close,       3
.equ SYS_fstat,       5
.equ SYS_mmap,        9
.equ SYS_munmap,      11
.equ SYS_sigaction,   13
.equ SYS_setitimer,   38
.equ SYS_getpid,      39
.equ SYS_socket,      41
.equ SYS_accept,      43
.equ SYS_shutdown,    48
.equ SYS_bind,        49
.equ SYS_listen,      50
.equ SYS_setsockopt,  54
.equ SYS_fork,        57
.equ SYS_exit,        60
.equ SYS_wait4,       7
.equ SYS_unlink,      87
.equ SYS_stat,        4
.equ SYS_getdents64,  217
.equ SYS_unlinkat,    263
.equ SYS_renameat2,   316

## ── Linux struct stat offsets ─────────────────────────────────────────────────
## struct stat on Linux x86-64:
##   offset  0: st_dev   (8)
##   offset  8: st_ino   (8)
##   offset 16: st_nlink (8)
##   offset 24: st_mode  (4)   <-- was offset 4 on macOS
##   offset 28: st_uid   (4)
##   offset 32: st_gid   (4)
##   offset 36: pad
##   offset 40: st_rdev  (8)
##   offset 48: st_size  (8)   <-- was offset 96 on macOS
.equ STAT_SIZE,       144
.equ OFF_ST_MODE,     24
.equ OFF_ST_SIZE,     48

## ── Linux dirent64 offsets ────────────────────────────────────────────────────
## struct linux_dirent64:
##   offset  0: d_ino    (8)
##   offset  8: d_off    (8)
##   offset 16: d_reclen (2)
##   offset 18: d_type   (1)   <-- was offset 20 on macOS
##   offset 19: d_name   (...)  <-- was offset 21 on macOS
.equ OFF_D_RECLEN,    16
.equ OFF_D_TYPE,      18
.equ OFF_D_NAMLEN,    0        ## Linux dirent64 has no d_namlen! use strlen
.equ OFF_D_NAME,      19
.equ DT_DIR,          4

## ── Linux open() flags ────────────────────────────────────────────────────────
.equ O_RDONLY,        0
.equ O_WRONLY,        1
.equ O_CREAT,         0x40
.equ O_TRUNC,         0x200
.equ O_NOFOLLOW,      0x20000  ## Linux has O_NOFOLLOW, not O_NOFOLLOW_ANY
## Use O_NOFOLLOW everywhere O_NOFOLLOW_ANY was used

## ── Linux renameat2 flags ─────────────────────────────────────────────────────
.equ RENAME_NOREPLACE, 1       ## closest Linux equivalent to RENAME_NOFOLLOW_ANY
.equ AT_FDCWD,        -100     ## Linux AT_FDCWD = -100 (macOS was -2)
.equ AT_SYMLINK_NOFOLLOW, 0x100

## ── Linux mmap flags ─────────────────────────────────────────────────────────
.equ PROT_READ,       1
.equ MAP_PRIVATE,     2
.equ MAP_ANONYMOUS,   0x20

## ── Linux setsockopt ─────────────────────────────────────────────────────────
.equ SOL_SOCKET,      1        ## Linux SOL_SOCKET=1 (macOS was 0xFFFF)
.equ SO_REUSEADDR,    2        ## Linux SO_REUSEADDR=2 (macOS was 4)
.equ SO_RCVTIMEO,     20       ## Linux SO_RCVTIMEO=20 (macOS was 0x1006)
## Linux has no SO_NOSIGPIPE -- use MSG_NOSIGNAL on send, or signal(SIGPIPE,SIG_IGN)
.equ SO_NOSIGPIPE,    0        ## placeholder, handled differently

## ── signals ───────────────────────────────────────────────────────────────────
.equ SIGPIPE,         13
.equ SIGALRM,         14
.equ SIGCHLD,         17       ## Linux SIGCHLD=17 (macOS was 20)
.equ SIG_IGN,         1
.equ SIG_DFL,         0
.equ SA_NOCLDWAIT,    0x0010000 ## Linux SA_NOCLDWAIT

## ── errno values (Linux) ──────────────────────────────────────────────────────
.equ EPERM,           1
.equ ENOENT,          2
.equ EINTR,           4
.equ EFAULT,          14
.equ EACCES,          13
.equ EBUSY,           16
.equ ENOTDIR,         20
.equ EISDIR,          21
.equ EINVAL,          22
.equ EFBIG,           27
.equ ENOSPC,          28
.equ EROFS,           30
.equ EPIPE,           32
.equ EAGAIN,          11
.equ ENETDOWN,        100
.equ ENETUNREACH,     101
.equ ENETRESET,       102
.equ ECONNABORTED,    103
.equ ECONNRESET,      104
.equ ETIMEDOUT,       110
.equ ELOOP,           40
.equ ENAMETOOLONG,    36
.equ EHOSTDOWN,       112
.equ EHOSTUNREACH,    113
.equ EDQUOT,          122
.equ ENOTEMPTY,       39
.equ ECONNREFUSED,    111

## ── file type bits ────────────────────────────────────────────────────────────
.equ S_IFREG,         0x8000
.equ S_IFDIR,         0x4000

## ── buffer sizes ──────────────────────────────────────────────────────────────
.equ BUF_SIZE,        16384
