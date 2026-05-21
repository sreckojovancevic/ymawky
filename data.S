#include "defs.S"

### data.S -- x86-64 translation. No instruction changes needed here,
### just data declarations. All globals are the same layout.

.global file_des
.global buf
.global header_len
.global clientfd
.global filename_str
.global filename_len
.global docroot_len

.data
file_des:     .quad -1   # open file descriptor, -1 = none

.bss
buf:          .skip BUF_SIZE + 1
.balign 8
header_len:   .skip 8
clientfd:     .skip 8
filename_str: .skip 8
filename_len: .skip 8
docroot_len:  .skip 8
