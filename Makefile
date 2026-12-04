SCHEME ?= scheme
ZIG ?= zig
CAP ?=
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

.PHONY: build ghostty test bench clean $(TESTS:%=run/%)

# Phony so that Chez, which tracks what each object was built against,
# decides what is stale.
build: ghostty build/config.ss
	$(CAP) $(SCHEME) -q --script build.ss

# Zig decides what is stale in libghostty-vt.
ghostty: build/zig-packages.stamp
	cd $(GHOSTTY_SOURCE) && env ZIG_GLOBAL_CACHE_DIR=$(abspath build/zig-global-cache) \
	  ZIG_LOCAL_CACHE_DIR=$(abspath build/zig-cache) \
	  $(CAP) $(ZIG) build $(ZIG_OPTIONS) --prefix $(abspath $(GHOSTTY_PREFIX))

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
	@$(CAP) $(RUN) ./$(OBJ)/$(*:.sps=.so)

bench: build
	$(CAP) $(RUN) ./$(OBJ)/bench/bench.so

clean:
	rm -rf build
