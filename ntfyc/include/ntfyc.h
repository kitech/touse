#ifndef NTFYC_H
#define NTFYC_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define NTFYC_VERSION "0.2.0"

typedef enum ntfyc_err {
    NTFYC_OK = 0,
    NTFYC_ERR_INVALID = 1,
    NTFYC_ERR_NOMEM = 2,
    NTFYC_ERR_CURL = 3,
    NTFYC_ERR_PROTO = 4,
    NTFYC_ERR_HTTP = 5,
    NTFYC_ERR_IO = 6,
    NTFYC_ERR_TIMEOUT = 7,
    NTFYC_ERR_CLOSED = 8
} ntfyc_err;

typedef struct ntfyc_msg {
    char *id;
    char *event;      /* open, keepalive, message, ... */
    char *topic;
    char *message;
    char *title;
    char *tags;       /* comma-separated */
    char *click;
    char *icon;
    char *raw_json;
    long time;
    long expires;
    int priority;
} ntfyc_msg;

typedef struct ntfyc_publish_req {
    const char *base_url;   /* e.g. https://ntfy.sh */
    const char *topic;
    const char *message;
    const char *title;
    int priority;           /* 0 = unset, 1..5 */
    const char *tags;       /* comma-separated */
    const char *click;
    const char *icon;
    const char *attach;     /* external URL */
    const char *filename;
    const char *email;
    const char *delay;
    int markdown;           /* 0/1 */
    const char *token;      /* Bearer token, optional */
    const char *username;   /* basic auth, optional */
    const char *password;
    long timeout_ms;
    const char *proxy;      /* explicit proxy; NULL/empty -> environment */
} ntfyc_publish_req;

typedef struct ntfyc_publish_resp {
    long http_status;
    char *id;
    long time;
    char *body;
    size_t body_len;
} ntfyc_publish_resp;

typedef struct ntfyc_sub_req {
    const char *base_url;
    const char *topic;      /* comma-separated allowed */
    const char *since;      /* all, 10m, id, timestamp, latest */
    int poll;               /* 1=poll and close */
    int sched;              /* include scheduled */
    const char *id_filter;
    const char *message_filter;
    const char *title_filter;
    const char *priority_filter; /* e.g. high,urgent */
    const char *tags_filter;
    const char *token;
    const char *username;
    const char *password;
    long timeout_ms;        /* 0: stream default no timeout; poll default 15000 */
    const char *proxy;      /* explicit proxy; NULL/empty -> environment */
} ntfyc_sub_req;

/* return 0 to continue, non-zero to stop subscription */
typedef int (*ntfyc_msg_cb)(const ntfyc_msg *msg, void *user);

const char *ntfyc_errstr(ntfyc_err err);
const char *ntfyc_version(void);

ntfyc_err ntfyc_publish(const ntfyc_publish_req *req, ntfyc_publish_resp *resp);
void ntfyc_publish_resp_free(ntfyc_publish_resp *resp);

/* Low-level: parse one ntfy JSON message object. */
ntfyc_err ntfyc_parse_msg_json(const char *json, ntfyc_msg *out);

/* Poll/fetch JSON messages. poll=1 recommended. msgs allocated; free with ntfyc_msgs_free. */
ntfyc_err ntfyc_poll(const ntfyc_sub_req *req, ntfyc_msg **msgs, size_t *nmsgs);
void ntfyc_msg_free(ntfyc_msg *msg);
void ntfyc_msgs_free(ntfyc_msg *msgs, size_t nmsgs);

/* Subscribe JSON stream (/json). Blocks until stopped, error, timeout, or server closes. */
ntfyc_err ntfyc_subscribe_json(const ntfyc_sub_req *req, ntfyc_msg_cb cb, void *user);

#ifdef __cplusplus
}
#endif

#endif
