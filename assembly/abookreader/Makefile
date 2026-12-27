# GNU Make, gcc, GNU binutils, Linux x86-64
.DEFAULT_GOAL := all
.DELETE_ON_ERROR:
.PHONY: all system full static
all: system full
system: bin/system
full: bin/full
static: full

include ../asuite/reader.mk

asm := -g -fdebug-prefix-map="$(CURDIR)"=. -Wa,--fatal-warnings
link := -Wl,-z,noexecstack,-z,relro,-z,now,-z,defs,-z,text,--as-needed
static_link := -static-pie -nostdlib -Wl,-e,_start,--no-dynamic-linker
pkgs := glib-2.0 gobject-2.0 gio-2.0 libzip libxml-2.0 json-c \
	gdk-pixbuf-2.0 librsvg-2.0 libwebp libpng libturbojpeg libutf8proc \
	sqlite3 libpcre2-8 icu-uc

sources := $(sort $(wildcard src/*.S))
app := $(patsubst src/%.S,build/app/%.o,$(sources))
icu := ../asuite/deps/abi/include
# On ICU 78 both links consume exactly the same application objects.
# Other ICU majors need the host symbol suffix in two objects only.
system_objects := $(app)
ifneq ($(shell pkg-config --modversion icu-uc 2>/dev/null | cut -d. -f1),78)
system_objects := $(subst build/app/search.o,build/system/search.o,$(subst build/app/desktop.o,build/system/desktop.o,$(app)))
endif
build/app/%.o: src/%.S $(wildcard src/*.inc) $(icu)/unicode/uvernum.h Makefile
	@mkdir -p $(@D)
	@$(CC) $(asm) -fPIE -Isrc -I$(icu) -c $< -o $@
build/system/%.o: src/%.S $(wildcard src/*.inc) Makefile
	@mkdir -p $(@D)
	@$(CC) $(asm) -fPIE -Isrc $$(pkg-config --cflags icu-uc) -c $< -o $@
build/system/adapter.o: system.S src/abi.inc Makefile
	@mkdir -p $(@D)
	@$(CC) $(asm) -fPIE -Isrc -c $< -o $@

build/system.debug: $(system_objects) build/system/adapter.o
	@pkg-config --print-errors --exists $(pkgs)
	@$(CC) -pie $(link) -Wl,--wrap=zip_stat,-Map=$@.map -o $@ $^ $$(pkg-config --libs $(pkgs)) -pthread -lm
build/full.debug: $(app) $(suite_libs)
	@$(CC) $(static_link) $(link) -Wl,-Map=$@.map -o $@ $(filter %.o,$^) $(suite_flags)
	@LC_ALL=C readelf -Wld $@ > $@.elf
	@! grep -Eq 'INTERP|NEEDED|TEXTREL|RWE' $@.elf
	@grep -q GNU_STACK $@.elf && grep -q GNU_RELRO $@.elf
	@test -z "$$(nm --undefined-only $@)"
# A source ZIP may lose symlinks. Keep the sample beside the binaries.
sample := assets/the-wind-in-the-willows.epub
$(sample): ../../$(sample)
	@mkdir -p $(@D)
	@cp $< $@
bin/%: build/%.debug | $(sample)
	@mkdir -p bin
	objcopy --strip-all $< $@.tmp
	@mv $@.tmp $@

.PHONY: check
check: all
	@set -eu; ulimit -c 0; \
	for reader in bin/system bin/full; do \
		echo "Testing $$reader"; \
		for suite in cli terminal parity interactions scenarios; do \
			python3 -EB tests/$$suite.py $$reader; \
		done; \
	done

# A separate static executable records cross-object entries. No probe code
# is assembled or linked by the ordinary build, checks or benchmark.
.PHONY: observe
observe: build/full.debug
	@python3 -IB tests/observe.py prepare
	@$(CC) $(static_link) $(link) -Wl,@build/observe.args -o build/observe $(app) build/observe.S $(suite_flags)
	@python3 -IB tests/observe.py run > build/observed.md
	@cat build/observed.md
