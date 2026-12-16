NASM ?= nasm
B := build
BINS := $(B)/boot.bin $(B)/mbr.bin $(B)/lionsdos.sys $(B)/bootpay.bin

.DELETE_ON_ERROR:

all: $(B)/lionsdos.img

$(B)/boot.bin: boot/boot.asm
$(B)/mbr.bin: boot/mbr.asm
$(B)/lionsdos.sys: kernel/lionsdos.asm $(wildcard kernel/*)
$(B)/bootpay.bin: tests/bootpay.asm
$(BINS): | $(B)
	$(NASM) -f bin -I kernel/ -Wall -w-reloc-abs-word -o $@ $<

PROGS := $(B)/core.bin $(B)/write.bin $(B)/child.bin
$(PROGS): $(B)/%.bin: tests/progs/%.asm tests/progs/log.inc | $(B)
	$(NASM) -f bin -I tests/progs/ -Wall -w-reloc-abs-word -o $@ $<

$(B)/lionsdos.img: $(BINS) tools/mkimage.py
	python3 tools/mkimage.py $@ $(B)/lionsdos.sys

$(B):
	mkdir -p $@

test: all $(PROGS)
	python3 tests/test_boot.py -v
	python3 tests/test_dos.py -v

run: all
	qemu-system-i386 -m 4 -drive file=$(B)/lionsdos.img,format=raw,if=floppy

# Cycle-accurate XT for the tests: MartyPC's core plus our runner
MARTYPC := .emu/martypc
$(MARTYPC):
	git -c advice.detachedHead=false clone --depth 1 --branch 0.4.1 https://github.com/dbalsom/martypc.git $@

emu: $(MARTYPC)
	cd tests/xt && cargo build --release --locked --target-dir $(CURDIR)/.emu/target

clean:
	rm -rf $(B)

.PHONY: all test run emu clean
