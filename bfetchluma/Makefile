BUILD ?= ../.blbs/bfetchluma
PROFILE ?= release
LUMA ?= luma
LUMA_STD ?= /usr/local/lib/luma/std
CC ?= cc
AR ?= ar
FLAGS_debug := -O0 -debug
FLAGS_release := -O2

.PHONY: all
all: $(BUILD)/bfetchluma

$(BUILD)/artwork.lx: ../blbs/artwork.py ../fetch.c
	mkdir -p "$(@D)"
	python3 ../blbs/artwork.py luma "$@"

$(BUILD)/posix.o: ../blbs/posix.c ../blbs/posix.h
	mkdir -p "$(@D)"
	$(CC) -std=c11 -O2 -Wall -Wextra -Werror -c -o "$@" ../blbs/posix.c

$(BUILD)/libbfetchposix.a: $(BUILD)/posix.o
	$(AR) rcs "$@" "$<"

$(BUILD)/bfetchluma: fetch.lx $(BUILD)/artwork.lx $(BUILD)/libbfetchposix.a Makefile
	cp fetch.lx "$(BUILD)/fetch.lx"
	cd "$(BUILD)" && LIBRARY_PATH="$(abspath $(BUILD))" $(LUMA) fetch.lx \
		-l artwork.lx -l "$(LUMA_STD)/io.lx" -l "$(LUMA_STD)/libc.lx" \
		-name bfetchluma $(FLAGS_$(PROFILE)) --no-anim
