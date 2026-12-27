NASM ?= nasm
B := build
BINS := $(B)/boot.bin $(B)/mbr.bin $(B)/lionsdos.sys $(B)/command.com $(B)/bootpay.bin \
	$(B)/ansi.sys $(B)/emsdisk.sys $(B)/mem.com $(B)/fdisk.com \
	$(B)/format.com $(B)/sys.com $(B)/chkdsk.com $(B)/edit.com $(B)/attrib.com $(B)/label.com $(B)/more.com $(B)/less.com $(B)/man.com $(B)/find.com $(B)/sort.com $(B)/tree.com $(B)/comp.com $(B)/fc.com $(B)/xcopy.com $(B)/replace.com $(B)/diskcopy.com $(B)/diskcomp.com $(B)/lsblk.com $(B)/subst.com $(B)/join.com $(B)/assign.com $(B)/append.com $(B)/mode.com $(B)/loadfix.com $(B)/doskey.com $(B)/print.com $(B)/debug.com $(B)/exe2bin.com $(B)/keyb.com $(B)/loadmod.com $(B)/mount.com $(B)/setup.com

.DELETE_ON_ERROR:

all: $(B)/lionsdos.img

$(B)/boot.bin: boot/boot.asm
$(B)/mbr.bin: boot/mbr.asm
$(B)/lionsdos.sys: kernel/lionsdos.asm $(wildcard kernel/*)
$(B)/command.com: command/command.asm $(wildcard command/*)
$(B)/cmdlite.com: command/command.asm $(wildcard command/*) | $(B)
	$(NASM) -f bin -I command/ -DLITE -Wall -w-reloc-abs-word -o $@ $<
$(B)/bootpay.bin: tests/bootpay.asm
$(B)/ansi.sys: drivers/ansi.asm
$(B)/emsdisk.sys: drivers/emsdisk.asm
$(B)/mem.com: utils/mem.asm
$(B)/fdisk.com: utils/fdisk.asm utils/lib.inc kernel/partscan.inc $(B)/mbr.bin
$(B)/format.com: utils/format.asm utils/lib.inc utils/system.inc $(B)/boot.bin
$(B)/chkdsk.com: utils/chkdsk.asm utils/lib.inc
$(B)/edit.com: utils/edit.asm
$(B)/attrib.com: utils/attrib.asm utils/lib.inc
$(B)/label.com: utils/label.asm utils/lib.inc
$(B)/more.com: utils/more.asm
$(B)/less.com: utils/less.asm
$(B)/man.com: utils/man.asm utils/less.asm
$(B)/find.com: utils/find.asm utils/lib.inc utils/lines.inc
$(B)/sort.com: utils/sort.asm
$(B)/tree.com: utils/tree.asm
$(B)/comp.com: utils/comp.asm utils/pairs.inc
$(B)/fc.com: utils/fc.asm utils/pairs.inc
$(B)/xcopy.com: utils/xcopy.asm utils/pairs.inc utils/copy.inc
$(B)/replace.com: utils/replace.asm utils/pairs.inc utils/copy.inc
$(B)/diskcopy.com: utils/diskcopy.asm utils/floppy.inc utils/disks.inc kernel/partscan.inc
$(B)/diskcomp.com: utils/diskcomp.asm utils/diskcopy.asm utils/floppy.inc
$(B)/lsblk.com: utils/lsblk.asm utils/disks.inc
$(B)/dcchs.com: utils/diskcopy.asm utils/floppy.inc utils/disks.inc kernel/partscan.inc | $(B)
	$(NASM) -f bin -I kernel/ -I utils/ -DNOLBA -Wall -w-reloc-abs-word -o $@ $<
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
$(B)/mount.com: utils/mount.asm utils/kmd.inc
$(B)/setup.com: utils/setup.asm utils/lib.inc
$(B)/xms.kmd: modules/xms.asm modules/xmscore.asm modules/xmscore.inc utils/kmd.inc | $(B)
	$(NASM) -f bin -I modules/ -Wall -w-reloc-abs-word -o $(B)/xmslow.bin modules/xmscore.asm
	$(NASM) -f bin -I modules/ -DHIGH -Wall -w-reloc-abs-word -o $(B)/xmshigh.bin modules/xmscore.asm
	$(NASM) -f bin -I modules/ -I utils/ -I $(B)/ -Wall -w-reloc-abs-word -o $@ $<
$(B)/ltems.kmd: modules/ltems.asm modules/emscore.inc utils/kmd.inc | $(B)
	$(NASM) -f bin -I utils/ -I modules/ -Wall -w-reloc-abs-word -o $@ $<
$(B)/dosmgrtb.kmd: modules/dosmgrtb.asm utils/kmd.inc | $(B)
	$(NASM) -f bin -I utils/ -Wall -w-reloc-abs-word -o $@ $<
$(B)/atapi.kmd: modules/atapi.asm utils/kmd.inc | $(B)
	$(NASM) -f bin -I utils/ -Wall -w-reloc-abs-word -o $@ $<
$(B)/ata8086.kmd: modules/atapi.asm utils/kmd.inc | $(B)
	$(NASM) -f bin -I utils/ -DI8086 -Wall -w-reloc-abs-word -o $@ $<
$(B)/cdex.kmd: modules/cdex.asm modules/rockridge.inc utils/kmd.inc | $(B)
	$(NASM) -f bin -I utils/ -I modules/ -Wall -w-reloc-abs-word -o $@ $<
$(B)/imgdisk.kmd: modules/image.asm utils/kmd.inc | $(B)
	$(NASM) -f bin -I utils/ -Wall -w-reloc-abs-word -o $@ $<
$(B)/imgcd.kmd: modules/image.asm utils/kmd.inc | $(B)
	$(NASM) -f bin -I utils/ -DCD -Wall -w-reloc-abs-word -o $@ $<
MOUSEDRV = $(NASM) -f bin -I utils/ -I modules/ -Wall -w-reloc-abs-word -o $@ $<
MOUSE := $(B)/mouse.kmd $(B)/msmseser.kmd $(B)/lgmseser.kmd $(B)/msmseps2.kmd $(B)/lgmseps2.kmd $(B)/whmseser.kmd $(B)/whmseps2.kmd
$(MOUSE): modules/mousedet.inc utils/kmd.inc | $(B)
$(B)/mouse.kmd: modules/mouse.asm
	$(MOUSEDRV)
$(B)/msmseser.kmd: modules/mousedrv.asm
	$(MOUSEDRV) -DSERIAL
$(B)/lgmseser.kmd: modules/mousedrv.asm
	$(MOUSEDRV) -DSERIAL -DLG
$(B)/msmseps2.kmd: modules/mousedrv.asm
	$(MOUSEDRV) -DPS2
$(B)/lgmseps2.kmd: modules/mousedrv.asm
	$(MOUSEDRV) -DPS2 -DLG
$(B)/whmseser.kmd: modules/mousedrv.asm
	$(MOUSEDRV) -DSERIAL -DWH
$(B)/whmseps2.kmd: modules/mousedrv.asm
	$(MOUSEDRV) -DPS2 -DWH
$(B)/ne2000.kmd: modules/ne2000.asm utils/kmd.inc | $(B)
	$(NASM) -f bin -I utils/ -Wall -w-reloc-abs-word -o $@ $<
$(B)/tcpip.kmd: modules/tcpip.asm modules/tcp.inc utils/kmd.inc utils/tcpip.inc utils/ipaddr.inc | $(B)
	$(NASM) -f bin -I utils/ -I modules/ -Wall -w-reloc-abs-word -w-reloc-rel-word -o $@ $<
# the network tools: on a disk of their own (docs/NETWORK.md)
NET := $(B)/ne2000.kmd $(B)/tcpip.kmd $(B)/ping.com $(B)/host.com $(B)/ipconfig.com $(B)/nc.com \
       $(B)/ntpdate.com $(B)/tz.dat $(B)/telnet.com $(B)/curl.com $(B)/ftp.com \
       $(B)/curls.exe $(B)/certs.dat $(B)/ssh.exe $(B)/scp.com $(B)/netsetup.com $(B)/ldupdate.com
$(B)/tz.dat: utils/tz.txt tools/mktz.py | $(B)
	python3 tools/mktz.py $< $@
$(B)/ping.com $(B)/host.com $(B)/ipconfig.com $(B)/nc.com $(B)/ntpdate.com $(B)/telnet.com $(B)/curl.com $(B)/ftp.com: $(B)/%.com: utils/%.asm utils/net.inc utils/tcpip.inc utils/ipaddr.inc utils/kmd.inc utils/help.inc | $(B)
	$(NASM) -f bin -I utils/ -Wall -w-reloc-abs-word -o $@ $<
$(B)/telnet.com: utils/vt.inc utils/cp437.inc
$(B)/netsetup.com: utils/netsetup.asm utils/lib.inc utils/ipaddr.inc utils/help.inc | $(B)
	$(NASM) -f bin -I utils/ -Wall -w-reloc-abs-word -o $@ $<
$(B)/ldupdate.com: utils/ldupdate.asm utils/lib.inc utils/help.inc | $(B)
	$(NASM) -f bin -I utils/ -Wall -w-reloc-abs-word -o $@ $<
$(B)/scp.com: utils/scp.asm utils/help.inc | $(B)
	$(NASM) -i utils/ -o $@ $<
$(B)/curl.com $(B)/ftp.com: utils/conn.inc
net: $(NET)
$(B)/lfn.kmd: modules/lfn.asm utils/kmd.inc | $(B)
	$(NASM) -f bin -I utils/ -Wall -w-reloc-abs-word -o $@ $<
$(B)/emm386.kmd: modules/emm386.asm modules/xmscore.inc modules/emscore.inc utils/kmd.inc | $(B)
	$(NASM) -f bin -I utils/ -I modules/ -Wall -w-reloc-abs-word -w-reloc-abs-dword -w-reloc-rel-dword -o $@ $<
$(B)/umb30.386: modules/umb30.asm | $(B)
	$(NASM) -f bin -Wall -w-reloc-abs-word -w-reloc-abs-dword -o $@ $<
$(B)/help.dat: help/help.txt tools/mkhelp.py | $(B)
	python3 tools/mkhelp.py $< $@
$(B)/man.dat: help/help.txt help/man.txt tools/mkman.py tools/mkhelp.py | $(B)
	python3 tools/mkman.py help/help.txt help/man.txt $@
$(B)/keyboard.sys: tools/keyboard.py | $(B)
	python3 tools/keyboard.py > $@
$(B)/debug.com: utils/debug.asm utils/debugtab.inc
utils/debugtab.inc: tools/debugtab.py
	python3 tools/debugtab.py > $@
$(B)/sys.com: utils/sys.asm utils/lib.inc utils/system.inc $(B)/boot.bin
# every tool answers /? (behind their own rules: $< is the first source)
$(filter-out $(B)/command.com,$(filter %.com,$(BINS))): utils/help.inc
$(BINS): | $(B)
	$(NASM) -f bin -I kernel/ -I command/ -I utils/ -Wall -w-reloc-abs-word -o $@ $<

PROGS := $(B)/core.bin $(B)/write.bin $(B)/fcb.bin $(B)/child.bin $(B)/hostile.bin $(B)/fs.bin $(B)/kern.bin
$(PROGS): $(B)/%.bin: tests/progs/%.asm tests/progs/log.inc | $(B)
	$(NASM) -f bin -I tests/progs/ -Wall -w-reloc-abs-word -o $@ $<

$(B)/config.com $(B)/ansi.com $(B)/change.com $(B)/part.com $(B)/squeeze.com $(B)/clobber.com $(B)/lastfit.com $(B)/int2e.com $(B)/umb.com $(B)/xmstest.com $(B)/emstest.com $(B)/emschk.com $(B)/dosmgr.com $(B)/sharetst.com: $(B)/%.com: tests/progs/%.asm tests/progs/log.inc | $(B)
	$(NASM) -f bin -I tests/progs/ -Wall -w-reloc-abs-word -o $@ $<
$(B)/kmdtest.kmd: tests/progs/kmdtest.asm utils/kmd.inc | $(B)
	$(NASM) -f bin -I utils/ -Wall -w-reloc-abs-word -o $@ $<
$(B)/testdrv.sys: tests/progs/testdrv.asm tests/progs/log.inc | $(B)
	$(NASM) -f bin -I tests/progs/ -Wall -w-reloc-abs-word -o $@ $<

$(B)/pam.sys: tests/progs/pam.asm | $(B)
	$(NASM) -f bin -Wall -w-reloc-abs-word -o $@ $<

$(B)/t.com $(B)/pkttest.com $(B)/mouse.com $(B)/mousetst.com $(B)/badsec.com $(B)/keydump.com $(B)/v86.com $(B)/dmatest.com $(B)/redir.com $(B)/cdapi.com $(B)/cdent.com $(B)/vcpitest.com $(B)/vdstest.com $(B)/winimp.com $(B)/lfntest.com $(B)/doserr.com: $(B)/%.com: tests/progs/%.asm | $(B)
	$(NASM) -f bin -Wall -w-reloc-abs-word -o $@ $<

$(B)/lionsdos.img: $(BINS) $(B)/help.dat $(B)/man.dat $(B)/cmdlite.com $(B)/keyboard.sys $(B)/xms.kmd $(B)/emm386.kmd $(B)/umb30.386 $(B)/ltems.kmd $(B)/dosmgrtb.kmd $(B)/atapi.kmd $(B)/ata8086.kmd $(B)/cdex.kmd $(B)/imgdisk.kmd $(B)/imgcd.kmd $(B)/lfn.kmd $(MOUSE) tools/mkimage.py
	python3 tools/mkimage.py $@ $(B)/lionsdos.sys $(B)/command.com $(B)/cmdlite.com $(B)/ansi.sys $(B)/mem.com $(B)/fdisk.com $(B)/format.com $(B)/sys.com $(B)/chkdsk.com $(B)/edit.com $(B)/attrib.com $(B)/label.com $(B)/more.com $(B)/less.com $(B)/man.com $(B)/find.com $(B)/sort.com $(B)/tree.com $(B)/comp.com $(B)/fc.com $(B)/xcopy.com $(B)/replace.com $(B)/diskcopy.com $(B)/diskcomp.com $(B)/lsblk.com $(B)/subst.com $(B)/join.com $(B)/assign.com $(B)/append.com $(B)/mode.com $(B)/loadfix.com $(B)/doskey.com $(B)/print.com $(B)/debug.com $(B)/exe2bin.com $(B)/keyb.com $(B)/loadmod.com $(B)/mount.com $(B)/xms.kmd $(B)/emm386.kmd $(B)/umb30.386 $(B)/ltems.kmd $(B)/dosmgrtb.kmd $(B)/atapi.kmd $(B)/ata8086.kmd $(B)/cdex.kmd $(B)/imgdisk.kmd $(B)/imgcd.kmd $(B)/lfn.kmd $(MOUSE) $(B)/setup.com $(B)/keyboard.sys $(B)/help.dat $(B)/man.dat

# The network's C (netc/): the cryptography, for TLS and SSH. CRYPTEST.EXE
# checks it against tools/mktestvec.py's vectors; cryptest-host does on Linux
NETC_CRYPTO := sha2 chacha bn ec ed25519 rsa
NETC_CFLAGS = -q -zq -bt=dos -ml -0 -ox -s -wx -DBN_ASM -i=netc -i=$(WATCOM)/h
NETC_HDRS := netc/crypto.h netc/sha2tab.h netc/curves.h
$(B)/netc:
	mkdir -p $@
$(B)/netc/%.obj: netc/%.c $(NETC_HDRS) | $(B)/netc
	$(WATCOMENV) wcc $(NETC_CFLAGS) -fo=$@ $<
$(B)/netc/test.obj: netc/testvec.h
$(B)/netc/bnasm.obj: netc/bnasm.asm | $(B)/netc
	$(NASM) -f obj -o $@ $<
$(B)/cryptest.exe: $(B)/netc/test.obj $(patsubst %,$(B)/netc/%.obj,$(NETC_CRYPTO)) $(B)/netc/bnasm.obj
	{ echo "system dos"; echo "option quiet, stack=16384"; echo "name $@"; \
	  for f in $^; do echo "file $$f"; done; } > $(B)/netc/cryptest.lnk
	$(WATCOMENV) wlink @$(B)/netc/cryptest.lnk
NETC_TLS := tls x509 rand net curls $(NETC_CRYPTO)
$(B)/curls.exe: $(patsubst %,$(B)/netc/%.obj,$(NETC_TLS)) $(B)/netc/bnasm.obj $(B)/netc/dosasm.obj
	{ echo "system dos"; echo "option quiet, stack=16384"; echo "name $@"; \
	  for f in $^; do echo "file $$f"; done; } > $(B)/netc/curls.lnk
	$(WATCOMENV) wlink @$(B)/netc/curls.lnk
$(B)/netc/tls.obj $(B)/netc/x509.obj $(B)/netc/curls.obj: netc/tls.h netc/x509.h netc/net.h netc/rand.h
$(B)/netc/dosasm.obj: netc/dosasm.asm | $(B)/netc
	$(NASM) -f obj -o $@ $<
$(B)/certs.dat: utils/roots.txt tools/mkcerts.py | $(B)
	python3 tools/mkcerts.py $< $@
curls-host: | $(B)
	gcc -O2 -Wall -o $(B)/curls-host $(patsubst %,netc/%.c,tls x509 rand nethost curls $(NETC_CRYPTO))
.PHONY: curls-host
NETC_SSH := ssh sshmain rand net $(NETC_CRYPTO)
$(B)/ssh.exe: $(patsubst %,$(B)/netc/%.obj,$(NETC_SSH)) $(B)/netc/bnasm.obj $(B)/netc/dosasm.obj $(B)/netc/vtc.obj
	{ echo "system dos"; echo "option quiet, stack=16384"; echo "name $@"; \
	  for f in $^; do echo "file $$f"; done; } > $(B)/netc/ssh.lnk
	$(WATCOMENV) wlink @$(B)/netc/ssh.lnk
$(B)/netc/ssh.obj $(B)/netc/sshmain.obj: netc/ssh.h netc/net.h netc/rand.h
$(B)/netc/vtc.obj: netc/vtc.asm utils/vt.inc utils/cp437.inc | $(B)/netc
	$(NASM) -f obj -i utils/ -o $@ $<
ssh-host: | $(B)
	gcc -O2 -Wall -o $(B)/ssh-host $(patsubst %,netc/%.c,ssh sshmain rand nethost $(NETC_CRYPTO))
.PHONY: ssh-host
cryptest-host: | $(B)
	gcc -O2 -Wall -Wextra -o $(B)/cryptest-host netc/test.c $(patsubst %,netc/%.c,$(NETC_CRYPTO))
	$(B)/cryptest-host
.PHONY: cryptest-host

# LUA.EXE: Lua 5.5 (lua/src, as Lua.org ships it) built with Open Watcom
# for the 8086, large model. Its memory is limited to LUA_MAXMEM bytes;
# LUA_LIBS="utf8 debug" adds those libraries, which ours leaves out.
WATCOM ?= /usr/bin/watcom
LUA_MAXMEM ?= 262144
LUA_LIBS ?=
LUA_OPT ?= -os
LUA_FAST ?= lvm ldo ltable lgc lapi ltm lfunc lstring lobject
LUA_FASTOPT ?= -otexan
LUA_CORE := lapi lcode lctype ldebug ldo ldump lfunc lgc llex lmem lobject \
	lopcodes lparser lstate lstring ltable ltm lundump lvm lzio lauxlib \
	lbaselib lcorolib liolib lmathlib loadlib loslib lstrlib ltablib lua
LUA_OBJS := $(patsubst %,$(B)/lua/%.obj,$(LUA_CORE) $(if $(filter utf8,$(LUA_LIBS)),lutf8lib) \
	$(if $(filter debug,$(LUA_LIBS)),ldblib)) $(B)/lua/dos.obj $(B)/lua/dosinit.obj
LUA_CFLAGS := -q -zq -bt=dos -ml -0 $(LUA_OPT) -wx -fr -DLUA_32BITS=1 -DLUA_USE_C89 -DLUAI_MAXSTACK=3800 -DLUAI_MAXCCALLS=40 -zu -s \
	-DLUA_MAXMEM=$(LUA_MAXMEM)L $(if $(filter utf8,$(LUA_LIBS)),-DLUA_WITH_UTF8) \
	$(if $(filter debug,$(LUA_LIBS)),-DLUA_WITH_DEBUG) -i=lua/src -i=$(WATCOM)/h
WATCOMENV := WATCOM=$(WATCOM) PATH=$(WATCOM)/binl64:$(WATCOM)/binl:$$PATH
lua: $(B)/lua.exe
ifneq ($(wildcard $(WATCOM)/binl64/wcc),)
test: $(B)/lua.exe
endif
$(B)/lua.exe: $(LUA_OBJS)
	{ echo "system dos"; echo "option quiet, stack=4096, map=$(B)/lua/lua.map"; echo "name $@"; \
	  for f in $^; do echo "file $$f"; done; } > $(B)/lua/link.lnk
	$(WATCOMENV) wlink @$(B)/lua/link.lnk
$(B)/lua/%.obj: lua/src/%.c lua/src/*.h $(B)/lua/flags | $(B)/lua
	$(WATCOMENV) wcc $(LUA_CFLAGS) $(if $(filter $(LUA_FAST),$*),$(LUA_FASTOPT)) $(if $(filter lua,$*),-DluaL_newstate=dos_newstate -Dmain=lua_main) $(if $(filter loslib,$*),-Dl_system=dos_system) -fo=$@ $<
$(B)/lua/%.obj: lua/%.c lua/src/*.h $(B)/lua/flags | $(B)/lua
	$(WATCOMENV) wcc $(LUA_CFLAGS) -fo=$@ $<
$(B)/lua/flags: FORCE | $(B)/lua
	@echo '$(LUA_CFLAGS) $(LUA_FAST) $(LUA_FASTOPT)' | cmp -s - $@ || echo '$(LUA_CFLAGS) $(LUA_FAST) $(LUA_FASTOPT)' > $@
$(B)/lua:
	mkdir -p $@
FORCE:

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
	tests/test_command.py \
	tests/test_others.py \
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
	tests/test_wholedisk.py \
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
	tests/test_share.py \
	tests/test_umb.py \
	tests/test_xms.py \
	tests/test_emm386.py \
	tests/test_mouse.py \
	tests/test_redir.py \
	tests/test_lfn.py \
	tests/test_ems.py \
	tests/test_setup.py \
	tests/test_help.py \
	tests/test_man.py tests/test_mount.py tests/test_net.py \
	tests/test_lua.py

test test-web: export TMPDIR = $(TESTTMP)

# On 86Box (make 86box) and MartyPC (make emu), with real BIOSes. PC=qemu: QEMU
# in 86Box's place, quicker to set up, but too friendly to be the real test.
# FLOPPY=real: 86Box's diskettes as slow as real ones
# (not ?=: make has a PC of its own, the Pascal compiler)
ifeq ($(origin PC),default)
PC := 86box
endif
test: export PC := $(PC)
test: export FLOPPY := $(FLOPPY)

test: all $(PROGS) $(B)/t.com $(B)/keydump.com $(B)/config.com $(B)/ansi.com $(B)/change.com $(B)/part.com $(B)/squeeze.com $(B)/clobber.com $(B)/lastfit.com $(B)/int2e.com $(B)/umb.com $(B)/xmstest.com $(B)/emstest.com $(B)/emschk.com $(B)/dosmgr.com $(B)/sharetst.com $(B)/emsdisk.sys $(B)/xms.kmd $(B)/emm386.kmd $(B)/umb30.386 $(B)/v86.com $(B)/dmatest.com $(B)/redir.com $(B)/cdapi.com $(B)/cdent.com $(B)/vcpitest.com $(B)/vdstest.com $(B)/winimp.com $(B)/atapi.kmd $(B)/ata8086.kmd $(B)/cdex.kmd $(B)/imgdisk.kmd $(B)/imgcd.kmd $(B)/lfn.kmd $(MOUSE) $(B)/lfntest.com $(B)/doserr.com $(B)/dcchs.com $(B)/mousetst.com $(B)/ltems.kmd $(B)/dosmgrtb.kmd $(B)/kmdtest.kmd $(B)/testdrv.sys $(B)/pam.sys $(B)/badsec.com $(NET) $(B)/pkttest.com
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

# mTCP, the reference for the packet driver NE2000.KMD (GPLv3, binaries)
MTCP := .emu/mtcp/dhcp.exe
$(MTCP):
	mkdir -p .emu/mtcp
	curl -sfL -o .emu/mtcp/mtcp.zip https://www.brutman.com/mTCP/download/mTCP_2026-12-23.zip
	cd .emu/mtcp && unzip -oq mtcp.zip

emu: $(MARTYPC) $(CTMOUSE) $(MTCP)
	cd tests/xt && cargo build --release --locked --target-dir $(CURDIR)/.emu/target

# 86Box for the tests: many PCs with their own BIOS, no window. It has a socket
# to drive it; ours is the wheel and the debug port E9h for it (tests/86box). ROMs are the user's.
BOX86 := .emu/86box
BOX86_COMMIT := 285ef18eef60d148fdad3caf981a5b0175bf76ad
$(BOX86)/.patched: tests/86box/automation.patch tests/86box/network.patch
	mkdir -p $(BOX86)
	cd $(BOX86) && { [ -d .git ] || git init -q; } && \
	  git fetch -q --depth 1 https://github.com/86Box/86Box.git $(BOX86_COMMIT) && \
	  git checkout -q -f FETCH_HEAD && git apply $(CURDIR)/tests/86box/automation.patch \
	    $(CURDIR)/tests/86box/network.patch
	touch $@
86box: $(BOX86)/.patched
	cmake -S $(BOX86) -B $(BOX86)/build -G Ninja -DCMAKE_BUILD_TYPE=Release -DAUTOMATION=ON \
	  -DRTMIDI=OFF -DFLUIDSYNTH=OFF -DMUNT=OFF -DSOUNDCANVAS=OFF -DDISCORD=OFF -DLIBRASHADER=OFF \
	  -DDISASM=OFF -DRDV2X_FOUNDATION=OFF -DRDV2X_REGISTER_RESEARCH_CARDS=OFF
	ninja -C $(BOX86)/build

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
#          [BARE=1 | TEMPLATE=my.html] [VGA=1] [MOUSE=1] [ANSI=1] [TURBO=1] [DISK=40]
web: all $(B)/web/xtweb.js $(CTMOUSE)
	python3 tools/mkweb.py "$(GAME)" -o "$(B)/$(notdir $(GAME:/=)).html" $(if $(RUN),--run "$(RUN)") $(if $(TITLE),--title "$(TITLE)") $(if $(CREDIT),--credit "$(CREDIT)") $(if $(VGA),--vga) $(if $(MOUSE),--mouse) $(if $(ANSI),--ansi) $(if $(TURBO),--turbo) $(if $(DISK),--disk $(DISK)) $(if $(BARE),--bare) $(if $(TEMPLATE),--template "$(TEMPLATE)")

# The live demo, build/demo/index.html: LionsDOS with all its tools on an XT
# with VGA, mouse and a 40 MB disk; the player's own diskettes go into A:.
# LUA.EXE is on it when it is built ("make lua").
demo: all $(B)/web/xtweb.js $(B)/keyboard.sys
	python3 tools/mkdemo.py -o $(B)/demo/index.html

# The second demo, build/demo/doom/: Doom 1.9 shareware and its DOS/4GW on
# LionsDOS with XMS.KMD and DOS=HIGH, on a 32-bit PC emulated by v86
# (BSD-2-Clause, with SeaBIOS and VGABIOS: LGPL). Both are fetched and checked.
V86 := .emu/v86
V86_VERSION := 0.5.494
V86_COMMIT := 3d290f2fcdde31e41a70374fc87fc6ba19bc6849
$(V86)/libv86.js:
	mkdir -p $(V86)
	curl -sfL -o $(V86)/v86.tgz https://registry.npmjs.org/v86/-/v86-$(V86_VERSION).tgz
	for f in seabios.bin vgabios.bin; do \
	  curl -sfL -o $(V86)/$$f https://raw.githubusercontent.com/copy/v86/$(V86_COMMIT)/bios/$$f || exit 1; done
	cd $(V86) && sha256sum -c $(CURDIR)/web/v86.sha256
	tar xzf $(V86)/v86.tgz -C $(V86) --strip-components=1 package/LICENSE package/build/libv86.js package/build/v86.wasm
	mv $(V86)/build/* $(V86)/ && rmdir $(V86)/build
DOOM := .emu/doom19s.zip
$(DOOM):
	mkdir -p .emu
	curl -sfL -o $@.part https://youfailit.net/pub/idgames/idstuff/doom/doom19s.zip || \
	  curl -sfL -o $@.part https://ftpmirror1.infania.net/pub/idgames/idstuff/doom/doom19s.zip
	echo "cacf0142b31ca1af00796b4a0339e07992ac5f21bc3f81e7532fe1b5e1b486e6  $@.part" | sha256sum -c
	mv $@.part $@
doom: all $(V86)/libv86.js $(DOOM) $(CTMOUSE) $(B)/keyboard.sys
	python3 tools/mkdoom.py -o $(B)/demo/doom

# Distribution disks: 360k, 720k, 1200k, 1440k [SOURCE=where the source is]
# A diskette that tests EMSDISK.SYS with an EMS board's EMM, for 86Box or a
# real PC: EMM="LTEMM.EXE /p:D000" FORMAT=720 (or EMM="LTEMS.KMD /P:D000", ours),
# see tools/mkemstest.py
emstest-disk: $(BINS) $(B)/emstest.com $(B)/ltems.kmd
	python3 tools/mkemstest.py -o $(B)/emstest.img $(if $(FORMAT),-f $(FORMAT)) $(if $(EMM),--emm "$(EMM)")

dist: $(BINS) $(NET) $(B)/help.dat $(B)/man.dat $(B)/keyboard.sys $(B)/xms.kmd $(B)/emm386.kmd $(B)/umb30.386 $(B)/ltems.kmd $(B)/dosmgrtb.kmd $(B)/atapi.kmd $(B)/ata8086.kmd $(B)/cdex.kmd $(B)/imgdisk.kmd $(B)/imgcd.kmd $(B)/lfn.kmd $(MOUSE)
	python3 tools/mkdist.py -o $(B)/dist $(if $(SOURCE),--source "$(SOURCE)")

test-web: all $(B)/t.com $(B)/mouse.com $(B)/web/xtweb.js $(CTMOUSE)
	mkdir -p $(TESTTMP)
	python3 tests/test_web.py -v

clean:
	rm -rf $(B)

.PHONY: net emstest-disk all test run emu 86box web demo doom dist test-web clean trace lua FORCE
