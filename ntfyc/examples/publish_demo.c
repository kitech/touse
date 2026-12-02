#include "ntfyc.h"
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
    ntfyc_publish_req req = {0};
    ntfyc_publish_resp resp = {0};
    ntfyc_err rc;
    if (argc < 3) {
        fprintf(stderr, "usage: %s <topic> <message> [base_url]\n", argv[0]);
        return 2;
    }
    req.base_url = argc > 3 ? argv[3] : "https://ntfy.sh";
    req.topic = argv[1];
    req.message = argv[2];
    req.title = "ntfyc demo";
    req.proxy = getenv("NTFYC_PROXY");
    rc = ntfyc_publish(&req, &resp);
    if (rc != NTFYC_OK) {
        fprintf(stderr, "publish failed: %s http=%ld\n", ntfyc_errstr(rc), resp.http_status);
        ntfyc_publish_resp_free(&resp);
        return 1;
    }
    printf("ok id=%s time=%ld\n", resp.id ? resp.id : "", resp.time);
    ntfyc_publish_resp_free(&resp);
    return 0;
}
