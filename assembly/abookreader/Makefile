# GNU Make, gcc, GNU binutils, Linux x86-64
.DEFAULT_GOAL := all
.DELETE_ON_ERROR:
.PHONY: all system full next static
all: system full next
system: bin/system
full: bin/full
next: bin/next
static: full next

include ../asuite/reader.mk

asm := -g -fdebug-prefix-map="$(CURDIR)"=. -Wa,--fatal-warnings
link := -Wl,-z,noexecstack,-z,relro,-z,now,-z,defs,-z,text,--as-needed
static_link := -static-pie -nostdlib -Wl,-e,_start,--no-dynamic-linker
pkgs := glib-2.0 gobject-2.0 gio-2.0 libzip libxml-2.0 json-c \
	gdk-pixbuf-2.0 librsvg-2.0 libwebp libpng libturbojpeg libutf8proc \
	sqlite3 libpcre2-8 icu-uc

sources := $(sort $(wildcard src/*.S))
base := $(patsubst src/%.S,build/base/%.o,$(sources))
optimized := $(sort $(patsubst build/base/%,build/next/%,$(base)) build/next/covers.o)
icu := ../asuite/deps/abi/include
# On ICU 78, both links use the exact same 27 object files.
# Other ICU majors require the host's symbol suffix in two objects only.
system_objects := $(base)
ifneq ($(shell pkg-config --modversion icu-uc 2>/dev/null | cut -d. -f1),78)
system_objects := $(subst build/base/search.o,build/system/search.o,$(subst build/base/desktop.o,build/system/desktop.o,$(base)))
endif
build/base/%.o: src/%.S $(wildcard src/*.inc) $(icu)/unicode/uvernum.h Makefile
	@mkdir -p $(@D)
	@$(CC) $(asm) -fPIE -Isrc -I$(icu) -c $< -o $@
build/system/%.o: src/%.S $(wildcard src/*.inc) Makefile
	@mkdir -p $(@D)
	@$(CC) $(asm) -fPIE -Isrc $$(pkg-config --cflags icu-uc) -c $< -o $@

# Apply only the application optimizations to an independent staging copy.
build/staged: $(sources) $(wildcard src/*.inc next/*.S next/*.inc) next/reader.patch Makefile
	@mkdir -p build/src
	@cp src/*.S src/*.inc next/*.S next/*.inc build/src/
	@patch -s -d build/src -p1 --batch --forward --fuzz=0 < next/reader.patch
	@touch $@
build/next/%.o: build/staged $(icu)/unicode/uvernum.h Makefile
	@mkdir -p $(@D)
	@$(CC) $(asm) -fPIE -Ibuild/src -I$(icu) -c build/src/$*.S -o $@

build/system.debug: $(system_objects)
	@pkg-config --print-errors --exists $(pkgs)
	@$(CC) -pie $(link) -o $@ $^ $$(pkg-config --libs $(pkgs)) -pthread -lm
build/full.debug: $(base) $(suite_libs)
build/next.debug: $(optimized) $(suite_libs)
build/full.debug build/next.debug:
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
	for reader in bin/system bin/full bin/next; do \
		echo "Testing $$reader"; \
		for suite in cli terminal parity interactions scenarios; do \
			python3 -EB tests/$$suite.py $$reader; \
		done; \
	done
