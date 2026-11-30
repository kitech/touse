#include "ntfyc.h"
#include <assert.h>
#include <string.h>
#include <stdio.h>

int main(void) {
    ntfyc_msg msg;
    ntfyc_err rc = ntfyc_parse_msg_json(
        "{\"id\":\"abc\",\"time\":1,\"event\":\"message\",\"topic\":\"t\",\"message\":\"hi\",\"tags\":[\"a\",\"b\"],\"priority\":4}",
        &msg);
    assert(rc == NTFYC_OK);
    assert(msg.id && strcmp(msg.id, "abc") == 0);
    assert(msg.event && strcmp(msg.event, "message") == 0);
    assert(msg.topic && strcmp(msg.topic, "t") == 0);
    assert(msg.message && strcmp(msg.message, "hi") == 0);
    assert(msg.priority == 4);
    assert(msg.tags && strcmp(msg.tags, "a,b") == 0);
    ntfyc_msg_free(&msg);

    rc = ntfyc_parse_msg_json("{bad json}", &msg);
    assert(rc == NTFYC_ERR_PROTO);
    puts("ok");
    return 0;
}
