CC      ?= cc
CFLAGS  += -O2 -Wall -Wextra

all: 9cmd

# Static build so the binary runs in ANY container libc (musl, uclibc,
# scratch images). Fall back to dynamic if static libc isn't installed.
9cmd: 9cmd.c
	$(CC) -static $(CFLAGS) -s -o $@ $< 2>/dev/null || \
	$(CC) $(CFLAGS) -s -o $@ $<

check: 9cmd
	file 9cmd
	./9cmd 9clear </dev/null || true   # prints "requires an updated pane" without a socket

install: 9cmd
	@echo "Install with:  plugin $(CURDIR)/9container.bash   (from a Terminal9 pane)"

clean:
	rm -f 9cmd

.PHONY: all check install clean
