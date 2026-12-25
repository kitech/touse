#ifndef CURLFP_BACKEND_LINKED_IMPL_H
#define CURLFP_BACKEND_LINKED_IMPL_H
#include "backend_linked_common.h"

CURLcode rtfp_easy_impersonate(void *h, const char *target, int default_headers) {
    (void)h; (void)target; (void)default_headers;
    return CURLE_NOT_BUILT_IN;
}
#endif
