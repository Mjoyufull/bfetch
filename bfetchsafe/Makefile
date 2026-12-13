BUILD ?= ../.blbs/bfetchsafe
PROFILE ?= release
SAFECC ?= safecc
FLAGS_debug := -O0 -g
FLAGS_release := -O2
.PHONY: all
all: $(BUILD)/bfetchsafe
$(BUILD)/artwork.h: ../blbs/artwork.py ../fetch.c
	mkdir -p "$(@D)"
	python3 ../blbs/artwork.py c "$@"
$(BUILD)/bfetchsafe: fetch.c $(BUILD)/artwork.h Makefile
	$(SAFECC) -fsafe-c -Wall -Wextra -Werror $(FLAGS_$(PROFILE)) \
		-I"$(BUILD)" -o "$@" fetch.c
