#ifndef PUSHC_H
#define PUSHC_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(_WIN32) && defined(PUSHC_BUILD_DLL)
#define PUSHC_API __declspec(dllexport)
#elif defined(_WIN32) && defined(PUSHC_USE_DLL)
#define PUSHC_API __declspec(dllimport)
#elif defined(__GNUC__) || defined(__clang__)
#define PUSHC_API __attribute__((visibility("default")))
#else
#define PUSHC_API
#endif

#define PUSHC_VERSION "0.2.0"
#define PUSHC_CURL_MIN_VERSION_NUM 0x075600u /* 7.86.0 */
#define PUSHC_WS_QUEUE_MAX 256

typedef enum pushc_err {
    PUSHC_OK = 0,
    PUSHC_ERR_INVALID = 1,
    PUSHC_ERR_NOMEM = 2,
    PUSHC_ERR_CRYPTO = 3,
    PUSHC_ERR_CURL = 4,
    PUSHC_ERR_PROTO = 5,
    PUSHC_ERR_STATE = 6,
    PUSHC_ERR_UNSUPPORTED = 7,
    PUSHC_ERR_TIMEOUT = 8,
    PUSHC_ERR_CLOSED = 9,
    PUSHC_ERR_IO = 10,
    PUSHC_ERR_LIMIT = 11
} pushc_err;

typedef enum pushc_msg_type {
    PUSHC_MSG_NONE = 0,
    PUSHC_MSG_NOTIFICATION = 1,
    PUSHC_MSG_PING = 2,
    PUSHC_MSG_REGISTER = 3,
    PUSHC_MSG_HELLO = 4,
    PUSHC_MSG_ERROR = 5
} pushc_msg_type;

typedef struct pushc_curl_info {
    unsigned int runtime_version_num;
    const char *runtime_version;
    int supports_https;
    int supports_ws;
    int supports_wss;
    int meets_minimum;
} pushc_curl_info;

typedef struct pushc_sub_keys {
    uint8_t p256dh_private[32];
    uint8_t p256dh_public[65];
    uint8_t auth[16];
} pushc_sub_keys;

typedef struct pushc_vapid_keys {
    uint8_t private_key[32];
    uint8_t public_key[65];
} pushc_vapid_keys;

typedef struct pushc_send_req {
    const char *endpoint;
    const char *p256dh_b64url;
    const char *auth_b64url;
    const uint8_t *payload;
    size_t payload_len;
    int ttl;
    const char *urgency;
    const char *topic;
    const pushc_vapid_keys *vapid;
    const char *vapid_sub;
    long timeout_ms;
    const char *proxy; /* NULL/"" = 使用 libcurl 代理环境变量；否则覆盖 */
} pushc_send_req;

typedef struct pushc_send_resp {
    long http_status;
    char *body;
    size_t body_len;
} pushc_send_resp;

typedef struct pushc_ws_cfg {
    const char *endpoint;
    long connect_timeout_ms;
    const char *user_agent;
    const char *proxy; /* NULL/"" = 使用 libcurl 代理环境变量；否则覆盖 */
} pushc_ws_cfg;

typedef struct pushc_ws pushc_ws;

typedef struct pushc_msg {
    pushc_msg_type type;
    char *chid;
    char *version;
    uint8_t *data;
    size_t data_len;
    char *raw_json;
} pushc_msg;

typedef struct pushc_ack {
    const char *chid;
    const char *version;
} pushc_ack;

PUSHC_API const char *pushc_errstr(pushc_err err);
PUSHC_API const char *pushc_version(void);
PUSHC_API void pushc_free(void *p);

PUSHC_API pushc_err pushc_curl_check(pushc_curl_info *out);

PUSHC_API pushc_err pushc_b64url_encode(const uint8_t *in, size_t in_len,
                                        char *out, size_t out_cap, size_t *out_len);
PUSHC_API pushc_err pushc_b64url_decode(const char *in, uint8_t *out,
                                        size_t out_cap, size_t *out_len);

PUSHC_API pushc_err pushc_sub_keys_generate(pushc_sub_keys *out);
PUSHC_API pushc_err pushc_vapid_keys_generate(pushc_vapid_keys *out);
PUSHC_API pushc_err pushc_vapid_public_b64url(const pushc_vapid_keys *keys,
                                              char *out, size_t out_cap);

PUSHC_API pushc_err pushc_webpush_encrypt(const char *p256dh_b64url,
                                          const char *auth_b64url,
                                          const uint8_t *plaintext, size_t plaintext_len,
                                          uint8_t **ciphertext, size_t *ciphertext_len);
PUSHC_API pushc_err pushc_webpush_decrypt(const pushc_sub_keys *sub,
                                          const uint8_t *ciphertext, size_t ciphertext_len,
                                          uint8_t **plaintext, size_t *plaintext_len);

PUSHC_API pushc_err pushc_vapid_build_auth(const pushc_vapid_keys *keys,
                                           const char *endpoint,
                                           const char *sub,
                                           uint64_t exp_unix,
                                           char *auth_header, size_t auth_cap,
                                           char *crypto_key_header, size_t ck_cap);

PUSHC_API pushc_err pushc_webpush_send(const pushc_send_req *req, pushc_send_resp *resp);
PUSHC_API void pushc_send_resp_free(pushc_send_resp *resp);

PUSHC_API pushc_err pushc_ws_connect(const pushc_ws_cfg *cfg, pushc_ws **out);
PUSHC_API pushc_err pushc_ws_hello(pushc_ws *ws, const char *uaid, char *uaid_out, size_t uaid_out_cap);
PUSHC_API pushc_err pushc_ws_hello_ex(pushc_ws *ws, const char *uaid,
                                      const char *const *channel_ids, size_t n_channel_ids,
                                      char *uaid_out, size_t uaid_out_cap,
                                      long timeout_ms);
/* 最近一次 hello 返回的 UAID 与上次不同时返回 1；应用必须丢弃旧 UAID 下的 channelIDs/version。 */
PUSHC_API int pushc_ws_uaid_changed(const pushc_ws *ws);
/* 当前 UAID，内部指针；下一次 hello 或 pushc_ws_close 后失效。 */
PUSHC_API const char *pushc_ws_uaid(const pushc_ws *ws);
PUSHC_API pushc_err pushc_ws_register(pushc_ws *ws, const char *chid,
                                      char *endpoint_out, size_t endpoint_cap);
PUSHC_API pushc_err pushc_ws_register_ex(pushc_ws *ws, const char *chid,
                                         char *endpoint_out, size_t endpoint_cap,
                                         long timeout_ms);
PUSHC_API pushc_err pushc_ws_unregister(pushc_ws *ws, const char *chid);
PUSHC_API pushc_err pushc_ws_unregister_ex(pushc_ws *ws, const char *chid, long timeout_ms);
PUSHC_API pushc_err pushc_ws_recv(pushc_ws *ws, pushc_msg *out, long timeout_ms);
PUSHC_API pushc_err pushc_ws_ack(pushc_ws *ws, const char *chid, const char *version);
PUSHC_API pushc_err pushc_ws_ack_many(pushc_ws *ws, const pushc_ack *acks, size_t n);
PUSHC_API pushc_err pushc_ws_ping(pushc_ws *ws);
PUSHC_API void pushc_ws_close(pushc_ws *ws);
PUSHC_API void pushc_msg_free(pushc_msg *msg);

#ifdef __cplusplus
}
#endif

#endif /* PUSHC_H */
