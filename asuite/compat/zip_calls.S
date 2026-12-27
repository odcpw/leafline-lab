#include "compat/redirect.inc"
redirect zip_fdopen,az_fdopen
redirect zip_discard,az_discard
redirect zip_get_num_entries,az_get_num_entries
redirect zip_stat,az_stat
redirect zip_fopen_index,az_fopen_index
redirect zip_fread,az_fread
redirect zip_fclose,az_fclose
