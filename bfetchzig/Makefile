BUILD ?= ../.blbs/bfetchzig
PROFILE ?= release
ZIG ?= zig
MODE_debug := Debug
MODE_release := ReleaseSafe
.PHONY: all
all: $(BUILD)/bfetchzig
$(BUILD)/artwork.zig: ../blbs/artwork.py ../fetch.c
	mkdir -p "$(@D)"
	python3 ../blbs/artwork.py zig "$@"
$(BUILD)/bfetchzig: main.zig $(BUILD)/artwork.zig Makefile
	$(ZIG) build-exe -O $(MODE_$(PROFILE)) --cache-dir "$(BUILD)/cache" \
		-femit-bin="$@" --dep artwork -Mroot=main.zig -Martwork="$(BUILD)/artwork.zig"
