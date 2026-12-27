# Included from the assembly reader. Keep one private archive per component.
# Link order follows ASuite's static reader. These symbols are private ABIs.
components := json xml xmlops xmlreader sqlite sqlread sqlwrite png jpeg \
	webp webplossless vp8recon vp8output cairo gobject pixbuf svg svgpath \
	font gif icu utf8proc pcre gcore gunicode gcontainers gpath gthread \
	gregex checksum stdsys stdpath stdformat stdspawn stdstr stdalloc stdstart
core := abase64/base64 acrc32/crc32 azip/inflate/inflate azip/deflate/deflate \
	azip/archive/archive compat/adler compat/zframe compat/base64_calls \
	compat/crc_calls compat/zip_calls compat/zlib_calls
wrap := zip_fdopen zip_discard zip_get_num_entries zip_stat zip_fopen_index \
	zip_fread zip_fclose g_base64_encode g_base64_decode
archives := $(addprefix build/lib/libadep-,$(addsuffix .a,$(components)))
core_lib := build/lib/libasuite.a
suite_libs := $(archives) $(core_lib)
suite_flags := -Wl,--start-group $(archives) $(foreach fn,$(wrap),-Wl,--wrap=$(fn)) \
	$(core_lib) -Wl,--end-group

build/lib/libasuite.a: $(addprefix build/lib/,$(addsuffix .o,$(core)))
define component
build/lib/libadep-$(1).a: $(patsubst ../asuite/%.S,build/lib/%.o,$(sort $(wildcard ../asuite/deps/$(1)/*.S)))
endef
$(foreach name,$(components),$(eval $(call component,$(name))))

$(suite_libs):
	@$(RM) $@.tmp
	@$(AR) rcsD $@.tmp $^
	@mv $@.tmp $@

build/lib/deps/%.o: module_flags = -DAED_STATIC=1
build/lib/%.o: ../asuite/%.S ../asuite/reader.mk Makefile
	@mkdir -p $(@D)
	@$(CC) $(asm) -MMD -MP -fPIC -I../asuite $(module_flags) -c $< -o $@

-include $(wildcard build/lib/*/*.d build/lib/*/*/*.d)
