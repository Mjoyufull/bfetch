BUILD ?= ../.blbs/bfetchmilo
PROFILE ?= release
MILO ?= milo
FLAGS_debug := --debug
FLAGS_release := --release

.PHONY: all
all: $(BUILD)/bfetchmilo
$(BUILD)/artwork.milo: ../fetch.c ../blbs/artwork.py
	mkdir -p "$(@D)"
	python3 ../blbs/artwork.py milo "$@"

$(BUILD)/bfetchmilo: main.milo $(BUILD)/artwork.milo Makefile
	cp main.milo "$(BUILD)/main.milo"
	cd "$(BUILD)" && $(MILO) build $(FLAGS_$(PROFILE)) main.milo -o bfetchmilo
