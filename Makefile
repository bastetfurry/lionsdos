NASM ?= nasm
B := build
BINS := $(B)/boot.bin $(B)/mbr.bin $(B)/lionsdos.sys $(B)/bootpay.bin

all: $(B)/lionsdos.img

$(B)/boot.bin: boot/boot.asm
$(B)/mbr.bin: boot/mbr.asm
$(B)/lionsdos.sys: kernel/lionsdos.asm
$(B)/bootpay.bin: tests/bootpay.asm
$(BINS): | $(B)
	$(NASM) -f bin -Wall -w-reloc-abs-word -o $@ $<

$(B)/lionsdos.img: $(BINS) tools/mkimage.py
	python3 tools/mkimage.py $@ $(B)/lionsdos.sys

$(B):
	mkdir -p $@

test: all
	python3 tests/test_boot.py -v

run: all
	qemu-system-i386 -m 4 -drive file=$(B)/lionsdos.img,format=raw,if=floppy

clean:
	rm -rf $(B)

.PHONY: all test run clean
