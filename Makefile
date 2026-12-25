SCHEME ?= scheme
ZIG ?= zig
CAP ?=
CC ?= cc
TEST_ENV ?=
OBJ := build/obj
LIBDIRS := src::$(OBJ)/src:tests/lib::$(OBJ)/tests/lib
RUN := $(SCHEME) --libdirs $(LIBDIRS) --script tests/run.ss
TESTS := $(sort $(wildcard tests/*-test.sps))

GHOSTTY_SOURCE := vendor/ghostty
GHOSTTY_PREFIX := build/ghostty
# Ghostty's own build names the library for the system.
ifeq ($(shell uname -s),Darwin)
GHOSTTY_LIBRARY := $(GHOSTTY_PREFIX)/lib/libghostty-vt.0.dylib
else
GHOSTTY_LIBRARY := $(GHOSTTY_PREFIX)/lib/libghostty-vt.so.0
endif
ZIG_PACKAGES := $(wildcard vendor/zig-packages/*)
# A baseline CPU keeps the library runnable on any machine of its
# architecture; the caches live in build/ so the submodule's working tree
# stays clean.
ZIG_OPTIONS := -Demit-lib-vt=true -Doptimize=ReleaseFast -Dcpu=baseline

.PHONY: build ghostty static test-static test bench clean $(TESTS:%=run/%)

# Phony so that Chez, which tracks what each object was built against,
# decides what is stale.
build: ghostty build/config.ss
	$(CAP) $(SCHEME) -q --script build.ss

ZIG_BUILD = cd $(GHOSTTY_SOURCE) && env ZIG_GLOBAL_CACHE_DIR=$(abspath build/zig-global-cache) \
  ZIG_LOCAL_CACHE_DIR=$(abspath build/zig-cache) \
  $(CAP) $(ZIG) build $(ZIG_OPTIONS)

# Zig decides what is stale in libghostty-vt.
ghostty: build/zig-packages.stamp
	$(ZIG_BUILD) --prefix $(abspath $(GHOSTTY_PREFIX))

# Zig would download these from three hosts at the first build; loading the
# copies into its cache first lets a clone build without the network.
# Ghostty's own build takes any patch release of the minor version it names.
build/zig-packages.stamp: $(ZIG_PACKAGES)
	@v=$$($(ZIG) version 2>/dev/null); case "$$v" in 0.16.*) ;; *) echo "need Zig 0.16.x, found $${v:-none}" >&2; exit 1;; esac
	@mkdir -p build
	cd $(GHOSTTY_SOURCE) && for p in $(abspath $(ZIG_PACKAGES)); do \
	  env ZIG_GLOBAL_CACHE_DIR=$(abspath build/zig-global-cache) $(ZIG) fetch $$p > /dev/null || exit 1; done
	touch $@

build/config.ss:
	@mkdir -p build
	printf '(define libghostty-vt-path "%s")\n' "$(abspath $(GHOSTTY_LIBRARY))" > $@

# One process per test file, so a crash or leaked global state stays
# inside its file.
test: $(TESTS:%=run/%)

$(TESTS:%=run/%): run/%: build
	@$(CAP) env $(TEST_ENV) $(RUN) ./$(OBJ)/$(*:.sps=.so)

bench: build
	$(CAP) $(RUN) ./$(OBJ)/bench/bench.so

# libghostty-vt's C for a program that links it. STATIC_ZIG_OPTIONS names
# another system, such as -Dtarget=aarch64-ios.17.0. Zig's archive for Apple's
# systems defines memset and the stack protector's names, hidden ones that
# still bind every use in a program linked with it, whose guard would then be
# a constant; made local, they leave the program libSystem's.
STATIC := build/static
STATIC_LIBRARY := $(STATIC)/libghostty-vt.a
STATIC_ZIG_OPTIONS :=

static: build/zig-packages.stamp
	@rm -rf $(STATIC)
	$(ZIG_BUILD) $(STATIC_ZIG_OPTIONS) --prefix $(abspath $(STATIC))/zig
	cp $(STATIC)/zig/lib/libghostty-vt.a $(STATIC_LIBRARY)
ifeq ($(shell uname -s),Darwin)
	cd $(STATIC) && printf '%s\n' ___stack_chk_fail ___stack_chk_guard _memset > localize.txt && \
	for o in libghostty-vt-static_zcu.o compiler_rt.o; do \
	  ar x libghostty-vt.a $$o && chmod 644 $$o && \
	  nm -g $$o | awk '$$2 ~ /^[A-TV-Z]$$/ {print $$3}' | LC_ALL=C sort -u | LC_ALL=C comm -23 - localize.txt > keep.txt && \
	  nmedit -s keep.txt $$o && ar r libghostty-vt.a $$o && rm $$o || exit 1; done && \
	ranlib libghostty-vt.a && rm localize.txt keep.txt
endif

# A Chez with the archive inside, from the kernel that make install puts
# beside Chez's boot files. The linker drops an archive's unused members and
# hides a program's names from dlsym unless told otherwise.
SCHEME_FOLDER = $(dir $(shell command -v $(SCHEME)))
CHEZ_FOLDER = $(patsubst %/,%,$(dir $(firstword $(wildcard $(SCHEME_FOLDER)main.o $(SCHEME_FOLDER)../lib/csv*/*/main.o))))
ifeq ($(shell uname -s),Darwin)
LINK_WHOLE = -Wl,-force_load,$(1) -liconv -lncurses -lm
else
LINK_WHOLE = -rdynamic -Wl,--whole-archive $(1) -Wl,--no-whole-archive -ltinfo -lm -pthread
endif

$(STATIC)/scheme: static
	$(CC) -o $@ $(CHEZ_FOLDER)/main.o $(CHEZ_FOLDER)/libkernel.a $(CHEZ_FOLDER)/liblz4.a $(CHEZ_FOLDER)/libz.a \
	  $(call LINK_WHOLE,$(STATIC_LIBRARY))
	ln -sf $(CHEZ_FOLDER)/petite.boot $(CHEZ_FOLDER)/scheme.boot $(STATIC)

test-static: build $(STATIC)/scheme
	@$(MAKE) --no-print-directory test SCHEME='$(CURDIR)/$(STATIC)/scheme' \
	  TEST_ENV=CHEZ_LIBGHOSTTY_LINKED=required

clean:
	rm -rf build
