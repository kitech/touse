#include "ntfyc.h"
#include <stdio.h>
#include <stdlib.h>

static int on_msg(const ntfyc_msg *msg, void *user) {
    (void)user;
    printf("[%s] %s: %s\n",
           msg->event ? msg->event : "",
           msg->topic ? msg->topic : "",
           msg->message ? msg->message : "");
    return 0;
}

int main(int argc, char **argv) {
    ntfyc_sub_req req = {0};
    ntfyc_err rc;
    if (argc < 2) {
        fprintf(stderr, "usage: %s <topic[,topic...]> [since] [base_url]\n", argv[0]);
        return 2;
    }
    req.base_url = argc > 3 ? argv[3] : "https://ntfy.sh";
    req.topic = argv[1];
    req.since = argc > 2 ? argv[2] : "all";
    req.poll = argc > 2 ? 1 : 0;
    req.proxy = getenv("NTFYC_PROXY");
    rc = ntfyc_subscribe_json(&req, on_msg, NULL);
    if (rc != NTFYC_OK) {
        fprintf(stderr, "sub failed: %s\n", ntfyc_errstr(rc));
        return 1;
    }
    return 0;
}
