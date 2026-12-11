BUILD ?= ../.blbs/bfetchspark
PROFILE ?= release
GPRBUILD ?= gprbuild
GNATPROVE ?= gnatprove
ARTWORK := $(BUILD)/generated/artwork.ads

.PHONY: all prove
all: $(ARTWORK)
	$(GPRBUILD) -p -P bfetchspark.gpr -XBUILD="$(abspath $(BUILD))" -XPROFILE=$(PROFILE)

prove: $(ARTWORK)
	$(GNATPROVE) -P bfetchspark.gpr -XBUILD="$(abspath $(BUILD))" -XPROFILE=$(PROFILE) \
		--mode=all --level=2 --report=all --checks-as-errors=on -j2

$(ARTWORK): ../fetch.c ../blbs/artwork.py
	mkdir -p "$(@D)"
	python3 ../blbs/artwork.py ada "$@"
