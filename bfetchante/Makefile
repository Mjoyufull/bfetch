BUILD ?= ../.blbs/bfetchante
PROFILE ?= release
ANTE ?= ante
ANTE_BACKEND ?= c
FLAGS_release := --release

.PHONY: all
all: $(BUILD)/bfetchante
$(BUILD)/bfetchante: fetch.an Makefile ../fetch.c ../blbs/artwork.py ../blbs/posix.c ../blbs/posix.h
	mkdir -p "$(@D)"
	$(CC) -O2 -c ../blbs/posix.c -o "$(BUILD)/posix.o"
	$(AR) rcs "$(BUILD)/libbfetchposix.a" "$(BUILD)/posix.o"
	python3 ../blbs/artwork.py ante "$(BUILD)/Artwork.an"
	cat fetch.an "$(BUILD)/Artwork.an" > "$(BUILD)/bfetchante.an"
	cd "$(BUILD)" && $(ANTE) --backend $(ANTE_BACKEND) -b --no-color $(FLAGS_$(PROFILE)) -L . -l bfetchposix bfetchante.an
