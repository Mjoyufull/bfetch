BUILD ?= ../.blbs/bfetchinko
PROFILE ?= release
INKO ?= inko
FLAGS_release := --release

.PHONY: all
all: $(BUILD)/bfetchinko

$(BUILD)/artwork.inko: ../fetch.c ../blbs/artwork.py
	mkdir -p "$(@D)"
	python3 ../blbs/artwork.py inko "$@"

$(BUILD)/bfetchinko: main.inko $(BUILD)/artwork.inko Makefile
	cp main.inko "$(BUILD)/bfetchinko.inko"
	cd "$(BUILD)" && $(INKO) build $(FLAGS_$(PROFILE)) -i . bfetchinko.inko
	cp "$(BUILD)/build/$(PROFILE)/bfetchinko" "$@"
