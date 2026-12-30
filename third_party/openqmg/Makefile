CC ?= gcc
CFLAGS ?= -std=c99 -O2 -Wall -Wextra -Wpedantic
SRCS = src/openqmg.c src/qmg_v11.c src/qmg_v15.c

all: openqmg

openqmg: $(SRCS) src/qmg_decode.h
	$(CC) $(CFLAGS) -o $@ $(SRCS)

clean:
	rm -f openqmg

.PHONY: all clean
