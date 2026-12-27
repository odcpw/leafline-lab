/* Only the spelling of five ICU 78 symbol names is used by the reader.
 * This is NOT a substitute ICU development header. The assembly subset
 * provides those symbols directly, so the standalone build needs no SDK. */
#ifndef AED_READER_ICU_ABI
#define AED_READER_ICU_ABI
#define U_ICU_ENTRY_POINT_RENAME(fn) fn ## _78
#endif
