BUILD ?= ../.blbs/bfetchcx
PROFILE ?= release
CX ?= cx
CX_BACKEND ?= llvm
CC ?= cc
AR ?= ar
FLAGS_release := --release-safe

.PHONY: all
all: $(BUILD)/bfetchcx

$(BUILD)/artwork.cx: ../blbs/artwork.py ../fetch.c
	mkdir -p "$(@D)"
	python3 ../blbs/artwork.py cx "$@"

$(BUILD)/posix.o: ../blbs/posix.c ../blbs/posix.h
	mkdir -p "$(@D)"
	$(CC) -std=c11 -O2 -Wall -Wextra -Werror -c -o "$@" ../blbs/posix.c

$(BUILD)/libbfetchposix.a: $(BUILD)/posix.o
	$(AR) rcs "$@" "$<"

$(BUILD)/bfetchcx: fetch.cx $(BUILD)/artwork.cx $(BUILD)/libbfetchposix.a Makefile
	$(CX) --backend=$(CX_BACKEND) $(FLAGS_$(PROFILE)) -o "$@" fetch.cx "$(BUILD)/artwork.cx" -L"$(BUILD)" -lbfetchposix
