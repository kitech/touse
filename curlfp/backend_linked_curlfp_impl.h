#ifndef CURLFP_BACKEND_LINKED_CURLFP_IMPL_H
#define CURLFP_BACKEND_LINKED_CURLFP_IMPL_H
#include "backend_linked_common.h"

/* 上游 curl-impersonate 补丁中的当前签名 */
extern CURLcode curl_easy_impersonate(CURL *curl, const char *target, int default_headers);

CURLcode rtfp_easy_impersonate(void *h, const char *target, int default_headers) {
    return curl_easy_impersonate((CURL*)h, target, default_headers);
}
#endif
