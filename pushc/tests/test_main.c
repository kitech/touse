#include "pushc.h"

#include <stdio.h>
#include <string.h>

static int fail(const char *msg) {
    fprintf(stderr, "FAIL: %s\n", msg);
    return 1;
}

int main(void) {
    pushc_curl_info ci;
    pushc_err err = pushc_curl_check(&ci);
    if (err != PUSHC_OK) return fail("curl_check");
    if (!ci.runtime_version || ci.runtime_version_num == 0) return fail("curl version");
    printf("curl runtime: %s (0x%06x) https=%d ws=%d wss=%d min=%d\n",
           ci.runtime_version, ci.runtime_version_num,
           ci.supports_https, ci.supports_ws, ci.supports_wss, ci.meets_minimum);
    if (strcmp(pushc_version(), PUSHC_VERSION) != 0) return fail("version");
    if (strcmp(pushc_errstr(PUSHC_OK), "ok") != 0) return fail("errstr");
    printf("ok\n");
    return 0;
}
