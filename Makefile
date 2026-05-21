# Makefile -- ymawky Linux x86-64
#
# Requires: gcc or clang, GNU as (via gcc -x assembler-with-cpp)
# Build:    make
# Clean:    make clean
# Run:      ./ymawky [port]
# Debug:    ./ymawky d   (no fork, single-process for easy gdb/strace)

CC      = gcc
ASFLAGS = -x assembler-with-cpp -Wall
LDFLAGS = -nostdlib -static    # no libc -- we do raw syscalls
TARGET  = ymawky

SRCS = ymawky.S data.S util.S parse.S file.S header.S get.S put.S delete.S options.S directory.S
OBJS = $(SRCS:.S=.o)

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(OBJS)
	$(CC) $(LDFLAGS) -o $@ $^

%.o: %.S defs.S config.S
	$(CC) $(ASFLAGS) -c -o $@ $<

clean:
	rm -f $(OBJS) $(TARGET)
