SHELL := /bin/bash
.DELETE_ON_ERROR:
.DEFAULT_GOAL := image

BUILD ?= $(HOME)/.cache/386linux
DIST ?= $(CURDIR)/dist
JOBS ?= $(shell nproc)
SIZE_MIB ?= 1152
IMAGE_TMPDIR ?= $(if $(TMPDIR),$(TMPDIR),$(BUILD)/image-tmp)
UPSTREAM ?= $(BUILD)/upstream
KERNEL_SRC := $(UPSTREAM)/linux-7.3/source
KERNEL_OUT ?= $(BUILD)/kernel
SDK ?= $(BUILD)/sdk
KERNEL_CROSS ?= $(SDK)/bin/i386-linux-gnu-
ROOTS := $(BUILD)/roots
ROOTFS ?= $(ROOTS)/current
IMAGE := $(DIST)/386linux-7.3.0.img
export USERLAND_CACHE ?= $(BUILD)/downloads
export USERLAND_WORK ?= $(BUILD)/packages
export JOBS

PATCHES := $(wildcard kernel/patches/*.patch)
TARGET_POLICY := scripts/target-flags.sh
LIBC_PORT := $(wildcard toolchain/*)
SDK_SOURCES := $(BUILD)/sdk-sources.tsv
USER_INPUT := userland/sources.lock userland/sources.sha256 userland/packages.list \
              userland/build-order.list userland/resolve-order.pl \
              userland/packages.sh userland/archive.pl userland/install-native-config.pl userland/install-python-config.pl scripts/build-userland.sh \
              scripts/install-utf8-locale.sh \
              $(TARGET_POLICY) tests/userland.t tests/fixtures/startup.c $(wildcard userland/patches/*.patch) \
              $(shell find userland/overlay userland/vim -type f)

.PHONY: image kernel sources rootfs sdk cross latest test boot-test bochs-test
sources: $(UPSTREAM)/linux-7.3/manifest.json
$(UPSTREAM)/linux-7.3/manifest.json: scripts/kernel-update.pl kernel/policy/era.paths kernel/policy/drivers-7.3.keep kernel/policy/releases.sha256
	perl scripts/kernel-update.pl --version 7.3.0 --work-dir "$(UPSTREAM)"

latest:
	perl scripts/kernel-update.pl --latest --work-dir "$(UPSTREAM)"

.PHONY: latest-kernel
latest-kernel: sdk
	CROSS_COMPILE="$(KERNEL_CROSS)" perl scripts/kernel-update.pl --latest \
	    --work-dir "$(UPSTREAM)" --build-dir "$(BUILD)/latest-kernel"

.PHONY: kernel-archive
kernel-archive: $(DIST)/linux-7.3.0-386linux.tar.xz.sha256
$(DIST)/linux-7.3.0-386linux.tar.xz: $(UPSTREAM)/linux-7.3/manifest.json kernel/configs/.config $(PATCHES) scripts/build-kernel.sh
	bash scripts/build-kernel.sh --source-archive "$(KERNEL_SRC)" "$(BUILD)/kernel-archive"
	@mkdir -p "$(DIST)"
	cp "$(BUILD)/kernel-archive/linux-7.3.0-386linux.tar.xz" "$@.tmp" && mv -f "$@.tmp" "$@"

kernel: $(KERNEL_OUT)/bzImage
$(KERNEL_OUT)/bzImage: $(UPSTREAM)/linux-7.3/manifest.json $(SDK)/.glibc-built kernel/configs/.config $(PATCHES) scripts/build-kernel.sh
	CROSS_COMPILE="$(KERNEL_CROSS)" bash scripts/build-kernel.sh "$(KERNEL_SRC)" "$(KERNEL_OUT)"

# Both aliases bootstrap the complete GNU compiler and target libraries. The
# link trace must show every target input resolving inside this SDK.
cross sdk: $(SDK)/.glibc-built
$(SDK_SOURCES): userland/sources.lock userland/sources.sha256 userland/archive.pl
	@mkdir -p "$(@D)"
	@set -eu; tmp=$$(mktemp "$@.XXXXXXXX"); \
	trap 'rm -f -- "$$tmp"' EXIT; \
	perl userland/archive.pl manifest binutils gcc glibc >"$$tmp"; \
	if ! cmp -s "$$tmp" "$@"; then mv -f -- "$$tmp" "$@"; fi

$(SDK)/.glibc-built: $(SDK_SOURCES) $(UPSTREAM)/linux-7.3/manifest.json scripts/build-cross.sh scripts/build-glibc.sh scripts/install-utf8-locale.sh scripts/install-kernel-headers.sh $(PATCHES) $(TARGET_POLICY) $(LIBC_PORT) $(wildcard userland/patches/libatomic-*.patch) tests/sdk-link.t tests/sdk-runtimes.t tests/target-flags.t
	bash scripts/build-cross.sh "$(KERNEL_SRC)" "$(SDK)"
	touch "$@"

rootfs: $(ROOTFS)/usr/share/386linux/packages.tsv
$(ROOTFS)/usr/share/386linux/packages.tsv: $(SDK)/.glibc-built $(USER_INPUT)
	@mkdir -p "$(ROOTS)"
	@set -eu; \
	generation=$$(mktemp -d "$(ROOTS)/release.XXXXXXXX"); \
	TOOLCHAIN="$(SDK)" bash scripts/build-userland.sh "$$generation/rootfs"; \
	ln -s "$$generation/rootfs" "$$generation/active"; \
	mv -Tf "$$generation/active" "$(ROOTFS)"

image: $(IMAGE).sha256 $(DIST)/386linux-7.3.0.packages.txt
$(IMAGE): $(KERNEL_OUT)/bzImage $(ROOTFS)/usr/share/386linux/packages.tsv scripts/build-image.pl scripts/lib/BootMessage.pm scripts/lib/MergedUsr.pm image/boot.msg image/syslinux.cfg
	@mkdir -p "$(IMAGE_TMPDIR)"
	TMPDIR="$(abspath $(IMAGE_TMPDIR))" fakeroot -- perl scripts/build-image.pl --kernel "$(KERNEL_OUT)/bzImage" \
	    --modules "$(KERNEL_OUT)/modules" --rootfs "$(ROOTFS)" --output "$@" \
	    --cache "$(USERLAND_CACHE)" --size-mib "$(SIZE_MIB)"

$(DIST)/%.sha256: $(DIST)/%
	cd "$(DIST)" && sha256sum "$*" > "$*.sha256.tmp" && mv -f "$*.sha256.tmp" "$*.sha256"

$(DIST)/386linux-7.3.0.packages.txt: $(ROOTFS)/usr/share/386linux/packages.tsv
	@mkdir -p "$(DIST)"
	cp "$<" "$@.tmp" && mv -f "$@.tmp" "$@"

test:
	prove tests/*.t

.PHONY: check-gnu-releases
check-gnu-releases:
	perl scripts/check-gnu-releases.pl

boot-test: image
	IMAGE="$(IMAGE)" BOOT_TEST=1 BOOT_DHCP=1 prove -v tests/image.t tests/qemu-boot.t tests/qemu-vga.t

bochs-test: image
	@test -n "$(BOCHS_386)" || { echo 'Set BOCHS_386 and BOCHS_BIOS_DIR (see docs/testing.md)'; exit 1; }
	IMAGE="$(IMAGE)" BOCHS_386="$(BOCHS_386)" BOCHS_BIOS_DIR="$(BOCHS_BIOS_DIR)" prove -v tests/bochs-boot.t
