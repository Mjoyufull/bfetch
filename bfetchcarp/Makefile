BUILD ?= ../.blbs/bfetchcarp
PROFILE ?= release
CARP ?= carp
CFLAGS_debug := -O0 -g
CFLAGS_release := -O2

.PHONY: all
all: $(BUILD)/bfetchcarp
$(BUILD)/bfetchcarp: fetch.carp Makefile ../fetch.c ../blbs/artwork.py ../blbs/posix.c ../blbs/posix.h
	mkdir -p "$(@D)"
	cp ../blbs/posix.h "$(BUILD)/posix.h"
	$(CC) -O2 -c ../blbs/posix.c -o "$(BUILD)/posix.o"
	printf '%s\n' '(Project.config "title" "bfetchcarp")' \
		'(Project.config "output-directory" "out")' \
		'(add-cflag "$(CFLAGS_$(PROFILE))")' \
		'(add-lib "$(abspath $(BUILD))/posix.o")' \
		'(load "artwork.carp")' '(load "fetch.carp")' > "$(BUILD)/project.carp"
	python3 ../blbs/artwork.py carp "$(BUILD)/artwork.carp"
	cp fetch.carp "$(BUILD)/fetch.carp"
	cd "$(BUILD)" && $(CARP) project.carp -b
	cp "$(BUILD)/out/bfetchcarp" "$@"
