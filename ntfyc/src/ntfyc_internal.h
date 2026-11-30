#ifndef NTFYC_INTERNAL_H
#define NTFYC_INTERNAL_H

#include "ntfyc.h"
#include <curl/curl.h>

typedef struct ntfyc_buf {
    char *data;
    size_t len;
    size_t cap;
} ntfyc_buf;

int ntfyc_buf_append(ntfyc_buf *b, const void *data, size_t len);
void ntfyc_buf_free(ntfyc_buf *b);

char *ntfyc_strdup(const char *s);
int ntfyc_header_safe(const char *s);
void ntfyc_msg_clear(ntfyc_msg *msg);

#endif
