NASM ?= nasm
B := build
BINS := $(B)/boot.bin $(B)/mbr.bin $(B)/lionsdos.sys $(B)/command.com $(B)/bootpay.bin \
	$(B)/ansi.sys $(B)/mem.com $(B)/fdisk.com \
	$(B)/format.com $(B)/sys.com $(B)/chkdsk.com $(B)/edit.com $(B)/attrib.com $(B)/label.com $(B)/more.com $(B)/less.com $(B)/find.com $(B)/sort.com $(B)/tree.com $(B)/comp.com $(B)/fc.com $(B)/xcopy.com $(B)/replace.com $(B)/diskcopy.com $(B)/diskcomp.com $(B)/subst.com $(B)/join.com $(B)/assign.com $(B)/append.com $(B)/mode.com $(B)/loadfix.com $(B)/doskey.com $(B)/print.com $(B)/debug.com $(B)/exe2bin.com $(B)/keyb.com $(B)/loadmod.com $(B)/setup.com

.DELETE_ON_ERROR:

all: $(B)/lionsdos.img

$(B)/boot.bin: boot/boot.asm
$(B)/mbr.bin: boot/mbr.asm
$(B)/lionsdos.sys: kernel/lionsdos.asm $(wildcard kernel/*)
$(B)/command.com: command/command.asm $(wildcard command/*)
$(B)/bootpay.bin: tests/bootpay.asm
$(B)/ansi.sys: drivers/ansi.asm
$(B)/mem.com: utils/mem.asm
$(B)/fdisk.com: utils/fdisk.asm utils/lib.inc kernel/partscan.inc $(B)/mbr.bin
$(B)/format.com: utils/format.asm utils/lib.inc utils/system.inc $(B)/boot.bin
$(B)/chkdsk.com: utils/chkdsk.asm utils/lib.inc
$(B)/edit.com: utils/edit.asm
$(B)/attrib.com: utils/attrib.asm utils/lib.inc
$(B)/label.com: utils/label.asm utils/lib.inc
$(B)/more.com: utils/more.asm
$(B)/less.com: utils/less.asm
$(B)/find.com: utils/find.asm utils/lib.inc utils/lines.inc
$(B)/sort.com: utils/sort.asm
$(B)/tree.com: utils/tree.asm
$(B)/comp.com: utils/comp.asm utils/pairs.inc
$(B)/fc.com: utils/fc.asm utils/pairs.inc
$(B)/xcopy.com: utils/xcopy.asm utils/pairs.inc utils/copy.inc
$(B)/replace.com: utils/replace.asm utils/pairs.inc utils/copy.inc
$(B)/diskcopy.com: utils/diskcopy.asm utils/floppy.inc
$(B)/diskcomp.com: utils/diskcomp.asm utils/diskcopy.asm utils/floppy.inc
$(B)/subst.com: utils/subst.asm
$(B)/join.com: utils/join.asm utils/subst.asm
$(B)/assign.com: utils/assign.asm
$(B)/append.com: utils/append.asm
$(B)/mode.com: utils/mode.asm
$(B)/loadfix.com: utils/loadfix.asm
$(B)/doskey.com: utils/doskey.asm
$(B)/print.com: utils/print.asm
$(B)/exe2bin.com: utils/exe2bin.asm
$(B)/keyb.com: utils/keyb.asm
$(B)/loadmod.com: utils/loadmod.asm utils/kmd.inc
$(B)/setup.com: utils/setup.asm utils/lib.inc
$(B)/xms.kmd: modules/xms.asm modules/xmscore.asm modules/xmscore.inc utils/kmd.inc | $(B)
	$(NASM) -f bin -I modules/ -Wall -w-reloc-abs-word -o $(B)/xmslow.bin modules/xmscore.asm
	$(NASM) -f bin -I modules/ -DHIGH -Wall -w-reloc-abs-word -o $(B)/xmshigh.bin modules/xmscore.asm
	$(NASM) -f bin -I modules/ -I utils/ -I $(B)/ -Wall -w-reloc-abs-word -o $@ $<
$(B)/keyboard.sys: tools/keyboard.py | $(B)
	python3 tools/keyboard.py > $@
$(B)/debug.com: utils/debug.asm utils/debugtab.inc
utils/debugtab.inc: tools/debugtab.py
	python3 tools/debugtab.py > $@
$(B)/sys.com: utils/sys.asm utils/lib.inc utils/system.inc $(B)/boot.bin
$(BINS): | $(B)
	$(NASM) -f bin -I kernel/ -I command/ -I utils/ -Wall -w-reloc-abs-word -o $@ $<

PROGS := $(B)/core.bin $(B)/write.bin $(B)/fcb.bin $(B)/child.bin $(B)/hostile.bin $(B)/fs.bin $(B)/kern.bin
$(PROGS): $(B)/%.bin: tests/progs/%.asm tests/progs/log.inc | $(B)
	$(NASM) -f bin -I tests/progs/ -Wall -w-reloc-abs-word -o $@ $<

$(B)/config.com $(B)/ansi.com $(B)/change.com $(B)/part.com $(B)/squeeze.com $(B)/clobber.com $(B)/lastfit.com $(B)/int2e.com $(B)/umb.com $(B)/xmstest.com: $(B)/%.com: tests/progs/%.asm tests/progs/log.inc | $(B)
	$(NASM) -f bin -I tests/progs/ -Wall -w-reloc-abs-word -o $@ $<
$(B)/kmdtest.kmd: tests/progs/kmdtest.asm utils/kmd.inc | $(B)
	$(NASM) -f bin -I utils/ -Wall -w-reloc-abs-word -o $@ $<
$(B)/testdrv.sys: tests/progs/testdrv.asm tests/progs/log.inc | $(B)
	$(NASM) -f bin -I tests/progs/ -Wall -w-reloc-abs-word -o $@ $<

$(B)/pam.sys: tests/progs/pam.asm | $(B)
	$(NASM) -f bin -Wall -w-reloc-abs-word -o $@ $<

$(B)/t.com $(B)/mouse.com $(B)/badsec.com $(B)/keydump.com: $(B)/%.com: tests/progs/%.asm | $(B)
	$(NASM) -f bin -Wall -w-reloc-abs-word -o $@ $<

$(B)/lionsdos.img: $(BINS) $(B)/keyboard.sys tools/mkimage.py
	python3 tools/mkimage.py $@ $(B)/lionsdos.sys $(B)/command.com $(B)/ansi.sys $(B)/mem.com $(B)/fdisk.com $(B)/format.com $(B)/sys.com $(B)/chkdsk.com $(B)/edit.com $(B)/attrib.com $(B)/label.com $(B)/more.com $(B)/less.com $(B)/find.com $(B)/sort.com $(B)/tree.com $(B)/comp.com $(B)/fc.com $(B)/xcopy.com $(B)/replace.com $(B)/diskcopy.com $(B)/diskcomp.com $(B)/subst.com $(B)/join.com $(B)/assign.com $(B)/append.com $(B)/mode.com $(B)/loadfix.com $(B)/doskey.com $(B)/print.com $(B)/debug.com $(B)/exe2bin.com $(B)/keyb.com $(B)/loadmod.com $(B)/xms.kmd $(B)/setup.com $(B)/keyboard.sys

# A debugging TSR that logs INT 21h calls; not on the disks.
trace: $(B)/trace.com
$(B)/trace.com: tools/trace.asm | $(B)
	$(NASM) -f bin -Wall -w-reloc-abs-word -o $@ $<

$(B):
	mkdir -p $@

# Where the tests make their disk images and QEMU its files. Not /tmp: that
# is often a small tmpfs in RAM. make test TESTTMP=/elsewhere to choose.
TESTTMP ?= $(HOME)/.tmp

# The suites run side by side, JOBS at a time (1: one after the other);
# each line they print is in build/test.log.
JOBS ?= 8
SUITES := tests/test_boot.py \
	tests/test_dos.py \
	tests/test_tools.py \
	tests/test_chkdsk.py \
	tests/test_edit.py \
	tests/test_attrib.py \
	tests/test_label.py \
	tests/test_more.py \
	tests/test_less.py \
	tests/test_find.py \
	tests/test_sort.py \
	tests/test_tree.py \
	tests/test_comp.py \
	tests/test_fc.py \
	tests/test_xcopy.py \
	tests/test_replace.py \
	tests/test_diskcopy.py \
	tests/test_badsec.py \
	tests/test_drives.py \
	tests/test_mode.py \
	tests/test_loadfix.py \
	tests/test_doskey.py \
	tests/test_print.py \
	tests/test_debug.py \
	tests/test_exe2bin.py \
	tests/test_keyb.py \
	tests/test_modules.py \
	tests/test_umb.py \
	tests/test_xms.py \
	tests/test_setup.py

test test-web: export TMPDIR = $(TESTTMP)

test: all $(PROGS) $(B)/t.com $(B)/keydump.com $(B)/config.com $(B)/ansi.com $(B)/change.com $(B)/part.com $(B)/squeeze.com $(B)/clobber.com $(B)/lastfit.com $(B)/int2e.com $(B)/umb.com $(B)/xmstest.com $(B)/xms.kmd $(B)/kmdtest.kmd $(B)/testdrv.sys $(B)/pam.sys $(B)/badsec.com
	mkdir -p $(TESTTMP)
	python3 tests/run.py -j $(JOBS) $(SUITES)

run: all
	qemu-system-i386 -m 4 -drive file=$(B)/lionsdos.img,format=raw,if=floppy

# Cycle-accurate XT for the tests: MartyPC's core plus our runner
MARTYPC := .emu/martypc
$(MARTYPC):
	git -c advice.detachedHead=false clone --depth 1 --branch 0.4.1 https://github.com/dbalsom/martypc.git $@

# Mouse driver, the version that runs on an 8088 (GPLv2, with its source)
CTMOUSE := .emu/ctmouse/ctmouse.exe
$(CTMOUSE):
	git clone https://github.com/davidebreso/ctmouse.git .emu/ctmouse
	git -C .emu/ctmouse -c advice.detachedHead=false checkout 0dd8f324bd465376ec3778c785f33398bf909619

emu: $(MARTYPC) $(CTMOUSE)
	cd tests/xt && cargo build --release --locked --target-dir $(CURDIR)/.emu/target

# The same XT as WebAssembly. Needs Rust's wasm32-unknown-unknown target and
# wasm-bindgen 0.2.100; both may be in .emu/rust.
# The AdLib is C: it needs clang, llvm-ar and the few headers in web/include.
WASMENV := PATH="$(CURDIR)/.emu/rust/bin:$$PATH" \
	CC_wasm32_unknown_unknown=clang AR_wasm32_unknown_unknown=llvm-ar \
	CFLAGS_wasm32_unknown_unknown="-isystem $(CURDIR)/web/include" \
	BINDGEN_EXTRA_CLANG_ARGS_wasm32_unknown_unknown="-isystem $(CURDIR)/web/include -fvisibility=default"
$(B)/web/xtweb.js: web/src/lib.rs web/Cargo.toml web/Cargo.lock tests/xt/src/pc.rs | $(B) $(MARTYPC)
	cd web && $(WASMENV) cargo build --release --locked --target wasm32-unknown-unknown --target-dir $(CURDIR)/.emu/target
	$(WASMENV) wasm-bindgen --target no-modules --no-typescript --out-dir $(B)/web .emu/target/wasm32-unknown-unknown/release/xtweb.wasm

# make web GAME=folder [RUN="GAME.EXE /x"] [TITLE="My Game"] [CREDIT="by me"]
#          [BARE=1 | TEMPLATE=my.html] [VGA=1] [MOUSE=1] [ANSI=1] [TURBO=1]
web: all $(B)/web/xtweb.js $(CTMOUSE)
	python3 tools/mkweb.py "$(GAME)" -o "$(B)/$(notdir $(GAME:/=)).html" $(if $(RUN),--run "$(RUN)") $(if $(TITLE),--title "$(TITLE)") $(if $(CREDIT),--credit "$(CREDIT)") $(if $(VGA),--vga) $(if $(MOUSE),--mouse) $(if $(ANSI),--ansi) $(if $(TURBO),--turbo) $(if $(BARE),--bare) $(if $(TEMPLATE),--template "$(TEMPLATE)")

# Distribution disks: 360k, 720k, 1200k, 1440k [SOURCE=where the source is]
dist: $(BINS) $(B)/keyboard.sys
	python3 tools/mkdist.py -o $(B)/dist $(if $(SOURCE),--source "$(SOURCE)")

test-web: all $(B)/t.com $(B)/mouse.com $(B)/web/xtweb.js $(CTMOUSE)
	mkdir -p $(TESTTMP)
	python3 tests/test_web.py -v

clean:
	rm -rf $(B)

.PHONY: all test run emu web dist test-web clean trace
