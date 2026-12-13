BUILD ?= ../.blbs/bfetchrust
PROFILE ?= release
RUSTC ?= rustc
FLAGS_debug := -C opt-level=0 -g -C debug-assertions=yes
FLAGS_release := -C opt-level=2 -C debug-assertions=yes
.PHONY: all
all: $(BUILD)/bfetchrust
$(BUILD)/artwork.rs: ../blbs/artwork.py ../fetch.c
	mkdir -p "$(@D)"
	python3 ../blbs/artwork.py rust "$@"
$(BUILD)/bfetchrust: main.rs $(BUILD)/artwork.rs Makefile
	BFETCH_ARTWORK="$(abspath $(BUILD)/artwork.rs)" $(RUSTC) --edition=2024 \
		$(FLAGS_$(PROFILE)) -C overflow-checks=yes -o "$@" main.rs
