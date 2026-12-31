/*-
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * Copyright (c) 2026 Brian J. Downs
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY THE REGENTS AND CONTRIBUTORS ``AS IS'' AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED.  IN NO EVENT SHALL THE REGENTS OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
 * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
 * SUCH DAMAGE.
 */

#define _FILE_OFFSET_BITS 64
#define _DEFAULT_SOURCE
#include <ctype.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#include <curl/curl.h>

#include "github.h"

static const char GH_REQ_JSON_HEADER[] = "Accept: application/vnd.github+json";
static const char GH_REQ_VER_HEADER[] = "X-GitHub-Api-Version: 2026-03-10";
static const char GH_REQ_STAR_HEADER[] = "Accept: application/vnd.github.star+json";

#define DEFAULT_URL_SIZE 2048

static const int GH_DEFAULT_ATTEMPTS = 3;
static const int GH_DEFAULT_RETRY_BASE_MS = 500;
static const int GH_DEFAULT_RETRY_MAX_MS = 30000;

static const char GH_B64_PREFIX[] = "{\"content\":\"";
static const char GH_B64_SUFFIX[] = "\",\"encoding\":\"base64\"}";

struct gh_client {
    CURL *curl;
    char *token_header;
    char *user_agent;
    int verbose;
    long timeout;

    char *proxy;
    char *no_proxy;
    char *proxy_userpwd;

    gh_client_progress_cb_t progress_cb;
    void *progress_userdata;
    int xfer_direction;
    int64_t xfer_offset;
    int xfer_attempt;
    int xfer_max_attempts;
};

/**
 * Initialize global libcurl state once when the library is loaded. Doing this
 * before main() runs keeps client creation free of a shared init flag and
 * removes the need for an explicit global init call from the caller.
 */
__attribute__((constructor))
static void
gh_global_curl_init(void)
{
    (void)curl_global_init(CURL_GLOBAL_DEFAULT);
}

static char*
gh_strdup_or_null(const char *s)
{
    if (s == NULL) {
        return NULL;
    }

    size_t len = strlen(s) + 1;
    char *copy = calloc(len, sizeof(char));
    if (copy != NULL) {
        memcpy(copy, s, len);
    }

    return copy;
}

static void
gh_client_replace_string(char **dst, const char *src)
{
    char *copy = gh_strdup_or_null(src);
    if (src != NULL && copy == NULL) {
        return; /* keep the previous value when allocation fails */
    }

    free(*dst);
    *dst = copy;
}

static void
gh_sleep_ms(int ms)
{
    if (ms <= 0) {
        return;
    }

    struct timespec ts;
    ts.tv_sec = ms / 1000;
    ts.tv_nsec = (long)(ms % 1000) * 1000000L;

    while (nanosleep(&ts, &ts) != 0 && errno == EINTR) {
    }
}

static void
gh_retry_defaults(const gh_client_retry_opts_t *in, int *attempts,
                  int *base_ms, int *max_ms)
{
    *attempts = (in != NULL && in->max_attempts > 0)
                    ? in->max_attempts
                    : GH_DEFAULT_ATTEMPTS;
    if (*attempts < 1) {
        *attempts = 1;
    }

    *base_ms = (in != NULL && in->base_delay_ms > 0)
                   ? in->base_delay_ms
                   : GH_DEFAULT_RETRY_BASE_MS;
    *max_ms = (in != NULL && in->max_delay_ms > 0)
                  ? in->max_delay_ms
                  : GH_DEFAULT_RETRY_MAX_MS;
    if (*max_ms < *base_ms) {
        *max_ms = *base_ms;
    }
}

static int
gh_retryable(CURLcode res, int code)
{
    if (res == CURLE_ABORTED_BY_CALLBACK) {
        return 0;
    }

    if (res != CURLE_OK) {
        if (res == CURLE_COULDNT_RESOLVE_HOST ||
            res == CURLE_COULDNT_RESOLVE_PROXY ||
            res == CURLE_COULDNT_CONNECT ||
            res == CURLE_OPERATION_TIMEDOUT ||
            res == CURLE_SEND_ERROR ||
            res == CURLE_RECV_ERROR ||
            res == CURLE_GOT_NOTHING ||
            res == CURLE_PARTIAL_FILE ||
            res == CURLE_SSL_CONNECT_ERROR ||
            res == CURLE_AGAIN) {
            return 1;
        }
#ifdef CURLE_HTTP2
        if (res == CURLE_HTTP2) {
            return 1;
        }
#endif
#ifdef CURLE_HTTP2_STREAM
        if (res == CURLE_HTTP2_STREAM) {
            return 1;
        }
#endif
        return 0;
    }

    return code == 429 || code == 500 || code == 502 ||
           code == 503 || code == 504;
}

static int
gh_retry_delay_ms(const gh_client_response_t *response, int attempt,
                  int base_ms, int max_ms)
{
    if (response != NULL && response->retry_after > 0) {
        long long ms = (long long)response->retry_after * 1000LL;
        return ms > max_ms ? max_ms : (int)ms;
    }

    long long delay = (long long)base_ms;
    for (int i = 1; i < attempt; i++) {
        delay *= 2;
        if (delay >= max_ms) {
            return max_ms;
        }
    }

    return (int)delay;
}

static void
gh_client_response_reset(gh_client_response_t *response)
{
    if (response == NULL) {
        return;
    }

    free(response->resp);
    response->resp = NULL;
    free(response->err_msg);
    response->err_msg = NULL;

    response->size = 0;
    response->resp_code = 0;
    response->first_link[0] = '\0';
    response->next_link[0] = '\0';
    response->prev_link[0] = '\0';
    response->last_link[0] = '\0';
    response->resume_from = 0;
    response->bytes_written = 0;
    response->aborted_by_user = 0;
    response->retry_after = 0;

    if (response->rate_limit_data != NULL) {
        free(response->rate_limit_data->resource);
        response->rate_limit_data->resource = NULL;
        response->rate_limit_data->limit = 0;
        response->rate_limit_data->remaining = 0;
        response->rate_limit_data->reset = 0;
        response->rate_limit_data->used = 0;
    }
}

static void
gh_client_clear_error(gh_client_response_t *response)
{
    if (response == NULL) {
        return;
    }

    free(response->err_msg);
    response->err_msg = NULL;
}

static int
gh_progress_trampoline(void *clientp, curl_off_t dltotal, curl_off_t dlnow,
                       curl_off_t ultotal, curl_off_t ulnow)
{
    gh_client_t *client = (gh_client_t*)clientp;
    if (client == NULL || client->progress_cb == NULL) {
        return 0;
    }

    gh_client_progress_t progress;
    memset(&progress, 0, sizeof(progress));
    progress.offset = client->xfer_offset;
    progress.direction = client->xfer_direction;
    progress.attempt = client->xfer_attempt;
    progress.max_attempts = client->xfer_max_attempts;

    if (progress.direction == GH_PROGRESS_UPLOAD) {
        progress.total_known = ultotal > 0;
        progress.total = (int64_t)ultotal;
        progress.current = (int64_t)ulnow;
    } else {
        progress.total_known = dltotal > 0;
        progress.total = dltotal > 0 ? progress.offset + (int64_t)dltotal : 0;
        progress.current = progress.offset + (int64_t)dlnow;
    }

    return client->progress_cb(&progress, client->progress_userdata);
}

gh_client_t*
gh_client_new(const gh_client_options_t *opts)
{
    if (opts == NULL || opts->token == NULL || opts->token[0] == '\0') {
        return NULL;
    }

    gh_client_t *client = calloc(1, sizeof(gh_client_t));
    if (client == NULL) {
        return NULL;
    }

    client->curl = curl_easy_init();
    if (client->curl == NULL) {
        free(client);
        return NULL;
    }

    client->verbose = opts->verbose;
    client->timeout = opts->timeout;

    const char *ua = (opts->user_agent != NULL && opts->user_agent[0] != '\0')
                         ? opts->user_agent
                         : "bd-gh-c-lib";
    size_t ua_len = strlen("User-Agent: ") + strlen(ua) + 1;
    client->user_agent = calloc(ua_len, sizeof(char));
    if (client->user_agent == NULL) {
        curl_easy_cleanup(client->curl);
        free(client);
        return NULL;
    }
    strcpy(client->user_agent, "User-Agent: ");
    strcat(client->user_agent, ua);

    size_t token_len = strlen("Authorization: Bearer ") + strlen(opts->token) + 1;
    client->token_header = calloc(token_len, sizeof(char));
    if (client->token_header == NULL) {
        free(client->user_agent);
        curl_easy_cleanup(client->curl);
        free(client);
        return NULL;
    }
    strcpy(client->token_header, "Authorization: Bearer ");
    strcat(client->token_header, opts->token);

    client->proxy = gh_strdup_or_null(opts->proxy);
    client->no_proxy = gh_strdup_or_null(opts->no_proxy);
    client->proxy_userpwd = gh_strdup_or_null(opts->proxy_userpwd);

    if ((opts->proxy != NULL && client->proxy == NULL) ||
        (opts->no_proxy != NULL && client->no_proxy == NULL) ||
        (opts->proxy_userpwd != NULL && client->proxy_userpwd == NULL)) {
        free(client->proxy);
        free(client->no_proxy);
        free(client->proxy_userpwd);
        free(client->token_header);
        free(client->user_agent);
        curl_easy_cleanup(client->curl);
        free(client);
        return NULL;
    }

    return client;
}

void
gh_client_free(gh_client_t *client)
{
    if (client == NULL) {
        return;
    }

    if (client->curl != NULL) {
        curl_easy_cleanup(client->curl);
    }

    free(client->token_header);
    free(client->user_agent);
    free(client->proxy);
    free(client->no_proxy);
    free(client->proxy_userpwd);
    free(client);
}

void
gh_client_set_verbose(gh_client_t *client, int verbose)
{
    if (client == NULL) {
        return;
    }

    client->verbose = verbose;
}

void
gh_client_set_timeout(gh_client_t *client, long timeout)
{
    if (client == NULL) {
        return;
    }

    client->timeout = timeout;
}

void
gh_client_set_proxy(gh_client_t *client, const char *proxy)
{
    if (client == NULL) {
        return;
    }

    gh_client_replace_string(&client->proxy, proxy);
}

void
gh_client_set_no_proxy(gh_client_t *client, const char *no_proxy)
{
    if (client == NULL) {
        return;
    }

    gh_client_replace_string(&client->no_proxy, no_proxy);
}

void
gh_client_set_proxy_userpwd(gh_client_t *client, const char *userpwd)
{
    if (client == NULL) {
        return;
    }

    gh_client_replace_string(&client->proxy_userpwd, userpwd);
}

void
gh_client_set_progress_callback(gh_client_t *client,
                                gh_client_progress_cb_t cb,
                                void *userdata)
{
    if (client == NULL) {
        return;
    }

    client->progress_cb = cb;
    client->progress_userdata = userdata;
}

void
gh_client_clear_progress_callback(gh_client_t *client)
{
    if (client == NULL) {
        return;
    }

    client->progress_cb = NULL;
    client->progress_userdata = NULL;
}

void
gh_client_response_free(gh_client_response_t *res)
{
    if (res != NULL) {
        if (res->resp != NULL) {
            free(res->resp);
        }
        if (res->err_msg != NULL) {
            free(res->err_msg);
        }

        if (res->rate_limit_data != NULL) {
            if (res->rate_limit_data->resource != NULL) {
                free(res->rate_limit_data->resource);
            }
            free(res->rate_limit_data);
        }

        free(res);
        res = NULL;
    }
}

/**
 * Write a received response into a response type.
 */
static size_t
cb(char *data, size_t size, size_t nmemb, void *clientp)
{
    size_t realsize = size * nmemb;
    gh_client_response_t *res = (gh_client_response_t*)clientp;

    if (res->resp == NULL) {
        res->resp = calloc(res->size + realsize + 1, sizeof(char));
        if (res->resp == NULL) {
            return 0;
        }
    } else {
        char *ptr = realloc(res->resp, res->size + realsize + 1);
        if (ptr == NULL) {
            return 0;
        }
        res->resp = ptr;
    }

    memcpy(&(res->resp[res->size]), data, realsize);
    res->size += realsize;
    res->resp[res->size] = 0;

    return realsize;
}

typedef struct {
    char url[GH_MAX_URL_LEN];
    char rel[GH_MAX_URL_LEN];
} link_t;

/**
 * Parse out the URLs and info from the link header.
 */
static int
parse_link_header(const char *header, link_t *links, int count)
{
    int link_count = 0;
    char *saveptr = NULL;
    char *token = strtok_r((char *)header, ",", &saveptr);

    while (token != NULL && link_count < count) {
        char *url_start = strchr(token, '<');
        char *url_end = strchr(token, '>');
        char *rel_start = strstr(token, "rel=\"");
        char *rel_end = rel_start != NULL ? strchr(rel_start, '\"') : NULL;

        if (url_start && url_end && rel_start && rel_end) {
            *url_end = '\0';
            *rel_end = '\0';

            snprintf(links[link_count].url, GH_MAX_URL_LEN, "%s", url_start + 1);
            snprintf(links[link_count].rel, GH_MAX_URL_LEN, "%s", rel_start + 5);

            link_count++;
        }

        token = strtok_r(NULL, ",", &saveptr);
    }

    return link_count;
}

static inline uint64_t
str_to_uint64(const char *str)
{
    char *endptr;
    uint64_t result = strtoull(str, &endptr, 10);
    if (*endptr != '\0') {
        return 0;
    }

    return result;
}

/**
 * Process response header information.
 */
size_t
header_cb(char *buffer, size_t size, size_t nmemb, void *userdata)
{
    size_t total_size = size * nmemb;
    gh_client_response_t *response = (gh_client_response_t*)userdata;
    char line_buffer[4096];
    size_t copy_size = total_size;

    if (response == NULL) {
        return total_size;
    }

    if (copy_size >= sizeof(line_buffer)) {
        copy_size = sizeof(line_buffer) - 1;
    }
    memcpy(line_buffer, buffer, copy_size);
    line_buffer[copy_size] = '\0';

    char *saveptr = NULL;
    char *line = strtok_r(line_buffer, "\r\n", &saveptr);
    char *key = strsep(&line, ":");
    char *value = strsep(&line, "\n");

    if (key != NULL && value != NULL) {
        if (strcasecmp(key, "retry-after") == 0) {
            long seconds = strtol(value, NULL, 10);
            response->retry_after = seconds > 0 ? (int)seconds : 0;
        }

        if (response->rate_limit_data != NULL) {
            if (strcmp(key, "x-ratelimit-limit") == 0) {
                response->rate_limit_data->limit = str_to_uint64(value);
            }
            if (strcmp(key, "x-ratelimit-remaining") == 0) {
                response->rate_limit_data->remaining = str_to_uint64(value);
            }
            if (strcmp(key, "x-ratelimit-reset") == 0) {
                response->rate_limit_data->reset = str_to_uint64(value);
            }
            if (strcmp(key, "x-ratelimit-used") == 0) {
                response->rate_limit_data->used = str_to_uint64(value);
            }
            if (strcmp(key, "x-ratelimit-resource") == 0) {
                char *resource = value;
                while (*resource == ' ') {
                    resource++;
                }

                char *end = resource + strlen(resource);
                while (end > resource && end[-1] == ' ') {
                    end--;
                }
                *end = '\0';

                if (response->rate_limit_data->resource != NULL) {
                    free(response->rate_limit_data->resource);
                }
                response->rate_limit_data->resource = calloc(strlen(resource)+1, sizeof(char));
                strcpy(response->rate_limit_data->resource, resource);
            }
        }

        if (strcmp(key, "link") == 0) {
            int link_count = 1;
            for (int i = 0; value[i]; i++) {
                if (value[i] == ',') {
                    link_count++;
                }
            }

            link_t links[link_count];
            memset(links, 0, sizeof(links));
            int parsed = parse_link_header(value, links, link_count);

            for (int i = 0; i < parsed; i++) {
                if (strstr(links[i].rel, "first\"") != NULL) {
                    snprintf(response->first_link, sizeof(response->first_link), "%s", links[i].url);
                }
                if (strstr(links[i].rel, "prev\"") != NULL) {
                    snprintf(response->prev_link, sizeof(response->prev_link), "%s", links[i].url);
                }
                if (strstr(links[i].rel, "next") != NULL) {
                    snprintf(response->next_link, sizeof(response->next_link), "%s", links[i].url);
                }

                if (strstr(links[i].rel, "last\"") != NULL) {
                    snprintf(response->last_link, sizeof(response->last_link), "%s", links[i].url);
                }
            }
        }
    }

    return total_size;
}

static char*
gh_client_url_encode_path(const char *input);

static char*
gh_client_url_encode_segment(const char *input);

static void
gh_client_set_error(gh_client_response_t *response, const char *msg);

/**
 * Store the HTTP status code and turn curl/HTTP failures into err_msg.
 */
static void
gh_client_response_finish(CURL *handle, gh_client_response_t *response,
                          CURLcode res)
{
    long code = 0;

    if (handle != NULL) {
        curl_easy_getinfo(handle, CURLINFO_RESPONSE_CODE, &code);
    }

    if (code < 0) {
        code = 0;
    }
    response->resp_code = (uint16_t)code;

    if (res != CURLE_OK) {
        if (res == CURLE_ABORTED_BY_CALLBACK) {
            response->aborted_by_user = 1;
        }
        gh_client_set_error(response, curl_easy_strerror(res));
        if (response->resp != NULL) {
            free(response->resp);
            response->resp = NULL;
        }
        response->size = 0;
        return;
    }

    if (code >= 400 && response->err_msg == NULL) {
        char msg[32];

        snprintf(msg, sizeof(msg), "HTTP %ld", code);
        gh_client_set_error(response, msg);
    }
}

/**
 * Finish a transfer: store the status/error, release the request headers and
 * hand the response back to the caller. Every request path ends here.
 */
static gh_client_response_t*
gh_client_finish(CURL *handle, gh_client_response_t *response, CURLcode res,
                 struct curl_slist *headers)
{
    gh_client_response_finish(handle, response, res);
    curl_slist_free_all(headers);
    return response;
}

/**
 * Apply the per-client settings (proxy, progress, timeouts) and the common
 * request wiring to a handle. Response callbacks are installed by the
 * callers that know whether they want in-memory JSON or a file stream.
 */
static void
gh_set_common_curl_config(gh_client_t *client, CURL *handle,
                          struct curl_slist *headers, const char *url)
{
    curl_easy_reset(handle);
    curl_easy_setopt(handle, CURLOPT_NOSIGNAL, 1L);
    curl_easy_setopt(handle, CURLOPT_VERBOSE, client->verbose ? 1L : 0L);
    curl_easy_setopt(handle, CURLOPT_TIMEOUT, client->timeout);
    curl_easy_setopt(handle, CURLOPT_URL, url);
    curl_easy_setopt(handle, CURLOPT_FOLLOWLOCATION, 1L);
    curl_easy_setopt(handle, CURLOPT_MAXREDIRS, 10L);
    curl_easy_setopt(handle, CURLOPT_HTTPHEADER, headers);

    if (client->proxy != NULL) {
        curl_easy_setopt(handle, CURLOPT_PROXY, client->proxy);
    }
    if (client->no_proxy != NULL) {
        curl_easy_setopt(handle, CURLOPT_NOPROXY, client->no_proxy);
    }
    if (client->proxy_userpwd != NULL) {
        curl_easy_setopt(handle, CURLOPT_PROXYUSERPWD, client->proxy_userpwd);
    }

    if (client->progress_cb != NULL) {
        curl_easy_setopt(handle, CURLOPT_NOPROGRESS, 0L);
        curl_easy_setopt(handle, CURLOPT_XFERINFOFUNCTION,
                         gh_progress_trampoline);
        curl_easy_setopt(handle, CURLOPT_XFERINFODATA, (void*)client);
    } else {
        curl_easy_setopt(handle, CURLOPT_NOPROGRESS, 1L);
    }
}

/**
 * Common configuration for in-memory JSON/response requests.
 */
static void
gh_set_basic_curl_config(gh_client_t *client, CURL *handle,
                         struct curl_slist *headers, const char *url,
                         gh_client_response_t *response)
{
    client->xfer_direction = GH_PROGRESS_DOWNLOAD;
    client->xfer_offset = 0;
    client->xfer_attempt = 1;
    client->xfer_max_attempts = 1;

    gh_set_common_curl_config(client, handle, headers, url);
    curl_easy_setopt(handle, CURLOPT_HEADERFUNCTION, header_cb);
    curl_easy_setopt(handle, CURLOPT_HEADERDATA, response);
    curl_easy_setopt(handle, CURLOPT_WRITEFUNCTION, cb);
    curl_easy_setopt(handle, CURLOPT_WRITEDATA, (void*)response);
}

/**
 * Create and return a new pointer for response data.
 */
static inline gh_client_response_t*
gh_client_response_new()
{
    gh_client_response_t *resp = calloc(1, sizeof(gh_client_response_t));
    if (resp == NULL) {
        return NULL;
    }

    resp->rate_limit_data = calloc(1, sizeof(gh_client_rate_limit_data_t));

    return resp;
}

static gh_client_response_t*
gh_client_error_response(const char *msg)
{
    gh_client_response_t *response = gh_client_response_new();
    if (response != NULL) {
        gh_client_set_error(response, msg);
    }
    return response;
}

static size_t
gh_read_file_cb(char *buffer, size_t size, size_t nitems, void *userdata)
{
    FILE *fp = (FILE *)userdata;
    size_t want = size * nitems;

    if (want == 0) {
        return 0;
    }

    size_t got = fread(buffer, 1, want, fp);
    if (got == 0 && ferror(fp)) {
        return CURL_READFUNC_ABORT;
    }

    return got;
}

static int
gh_seek_file_cb(void *userdata, curl_off_t offset, int origin)
{
    FILE *fp = (FILE *)userdata;
    int whence = SEEK_SET;

    if (origin == SEEK_CUR) {
        whence = SEEK_CUR;
    } else if (origin == SEEK_END) {
        whence = SEEK_END;
    }

    if (fseeko(fp, (off_t)offset, whence) != 0) {
        return CURL_SEEKFUNC_FAIL;
    }

    return CURL_SEEKFUNC_OK;
}

static int
gh_file_write(void *userdata, const char *data, size_t len)
{
    FILE *fp = (FILE *)userdata;
    return fwrite(data, 1, len, fp) == len ? 0 : -1;
}

typedef struct {
    gh_client_t *client;
    gh_client_response_t *response;
    FILE *fp;
    gh_client_write_cb_t write;
    void *write_userdata;
    int allow_resume;
    int64_t resume_from;
    int64_t total_base;
    int64_t written;
    int64_t remote_total;
    int64_t content_range_start;
    int last_status;
    int accept_body;
    int truncated;
    int complete;
    int err;
} gh_download_state_t;

static size_t
gh_download_header_cb(char *buffer, size_t size, size_t nmemb, void *userdata)
{
    gh_download_state_t *state = (gh_download_state_t*)userdata;
    size_t total = size * nmemb;

    if (state == NULL) {
        return total;
    }

    size_t handled = header_cb(buffer, size, nmemb, state->response);
    if (handled != total) {
        return handled;
    }

    char line[4096];
    size_t copy = total;
    if (copy >= sizeof(line)) {
        copy = sizeof(line) - 1;
    }
    memcpy(line, buffer, copy);
    line[copy] = '\0';

    char *p = line;
    while (*p == ' ' || *p == '\t') {
        p++;
    }

    if (strncasecmp(p, "HTTP/", 5) == 0) {
        char *space = strchr(p, ' ');
        if (space != NULL) {
            int code = atoi(space + 1);
            state->last_status = code;
            state->accept_body = (code == 200 || code == 206);
            state->content_range_start = -1;
            state->remote_total = -1;
        }
    } else if (strncasecmp(p, "content-range:", 14) == 0) {
        char *value = p + 14;
        while (*value == ' ' || *value == '\t') {
            value++;
        }

        if (strncasecmp(value, "bytes */", 8) == 0) {
            long long total_len = 0;
            if (sscanf(value + 8, "%lld", &total_len) == 1) {
                state->remote_total = (int64_t)total_len;
            }
        } else if (strncasecmp(value, "bytes ", 6) == 0) {
            long long start = -1;
            long long end = -1;
            long long total_len = -1;
            if (sscanf(value + 6, "%lld-%lld/%lld",
                       &start, &end, &total_len) >= 2) {
                state->content_range_start = (int64_t)start;
                state->remote_total = (int64_t)total_len;
            }
        }

        if (state->last_status == 206 && !state->err) {
            int64_t expected = state->resume_from;
            if (state->content_range_start >= 0 &&
                state->content_range_start != expected) {
                state->err = 1;
                return 0;
            }
        }
    }

    return total;
}

static size_t
gh_download_write_cb(char *ptr, size_t size, size_t nmemb, void *userdata)
{
    gh_download_state_t *state = (gh_download_state_t*)userdata;
    size_t n = size * nmemb;

    if (state == NULL || state->write == NULL) {
        return 0;
    }

    /* Discard error bodies (4xx/5xx) and redirect bodies. */
    if (!state->accept_body) {
        return n;
    }

    /* A server that ignores Range answers with 200. Truncate the partial
     * file before writing the full body so the result is not corrupted. */
    if (state->allow_resume && state->fp != NULL &&
        state->resume_from > 0 && state->last_status == 200 &&
        !state->truncated) {
        if (fflush(state->fp) != 0 ||
            ftruncate(fileno(state->fp), 0) != 0 ||
            fseeko(state->fp, 0, SEEK_SET) != 0) {
            state->err = 1;
            return 0;
        }
        state->truncated = 1;
        state->resume_from = 0;
        state->total_base = 0;
        state->written = 0;
        if (state->client != NULL) {
            state->client->xfer_offset = 0;
        }
    }

    if (state->write(state->write_userdata, ptr, n) != 0) {
        state->err = 1;
        return 0;
    }

    state->written += (int64_t)n;
    return n;
}

static int
gh_url_is_api(const char *url)
{
    if (url == NULL) {
        return 0;
    }

    size_t base_len = strlen(GH_API_BASE_URL);
    return strncmp(url, GH_API_BASE_URL, base_len) == 0 &&
           (url[base_len] == '/' || url[base_len] == '\0');
}

static int
gh_url_is_https(const char *url)
{
    return url != NULL && strncmp(url, "https://", 8) == 0;
}

static gh_client_response_t*
gh_client_download_stream(gh_client_t *client, const char *url,
                          const gh_client_download_opts_t *opts,
                          gh_client_write_cb_t write, void *write_userdata,
                          FILE *fp, int64_t start, int allow_resume,
                          int include_token)
{
    gh_client_response_t *response = gh_client_response_new();
    if (response == NULL) {
        return NULL;
    }

    if (client == NULL) {
        gh_client_set_error(response, "error: client is NULL");
        return response;
    }

    if (include_token) {
        if (!gh_url_is_api(url)) {
            gh_client_set_error(response,
                                "error: url must be an api.github.com URL");
            return response;
        }
    } else if (!gh_url_is_https(url)) {
        gh_client_set_error(response, "error: url must be an https URL");
        return response;
    }

    char accept_header[256];
    const char *accept = (opts != NULL && opts->accept != NULL)
                             ? opts->accept
                             : "application/vnd.github+json";
    int accept_len = snprintf(accept_header, sizeof(accept_header),
                              "Accept: %s", accept);
    if (accept_len < 0 || (size_t)accept_len >= sizeof(accept_header)) {
        gh_client_set_error(response, "error: accept header too long");
        return response;
    }

    int max_attempts = GH_DEFAULT_ATTEMPTS;
    int base_ms = GH_DEFAULT_RETRY_BASE_MS;
    int max_ms = GH_DEFAULT_RETRY_MAX_MS;
    gh_retry_defaults(opts != NULL ? &opts->retry : NULL,
                      &max_attempts, &base_ms, &max_ms);

    /* A sink cannot be rewound, so it is always a single attempt. */
    if (!allow_resume) {
        max_attempts = 1;
        start = 0;
    }

    CURLcode res = CURLE_OK;

    for (int attempt = 1; attempt <= max_attempts; attempt++) {
        gh_client_response_reset(response);

        struct curl_slist *chunk = NULL;
        chunk = curl_slist_append(chunk, accept_header);
        if (include_token) {
            chunk = curl_slist_append(chunk, client->token_header);
            chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
        }
        chunk = curl_slist_append(chunk, client->user_agent);

        client->xfer_direction = GH_PROGRESS_DOWNLOAD;
        client->xfer_offset = start;
        client->xfer_attempt = attempt;
        client->xfer_max_attempts = max_attempts;

        gh_download_state_t state;
        memset(&state, 0, sizeof(state));
        state.client = client;
        state.response = response;
        state.fp = fp;
        state.write = write;
        state.write_userdata = write_userdata;
        state.allow_resume = allow_resume;
        state.resume_from = start;
        state.total_base = start;
        state.remote_total = -1;
        state.content_range_start = -1;

        gh_set_common_curl_config(client, client->curl, chunk, url);
        if (attempt > 1) {
            curl_easy_setopt(client->curl, CURLOPT_FRESH_CONNECT, 1L);
        }
        curl_easy_setopt(client->curl, CURLOPT_HEADERFUNCTION,
                         gh_download_header_cb);
        curl_easy_setopt(client->curl, CURLOPT_HEADERDATA, (void*)&state);
        curl_easy_setopt(client->curl, CURLOPT_WRITEFUNCTION,
                         gh_download_write_cb);
        curl_easy_setopt(client->curl, CURLOPT_WRITEDATA, (void*)&state);
        if (start > 0) {
            curl_easy_setopt(client->curl, CURLOPT_RESUME_FROM_LARGE,
                             (curl_off_t)start);
        }

        res = curl_easy_perform(client->curl);
        curl_slist_free_all(chunk);

        gh_client_response_finish(client->curl, response, res);
        response->resume_from = state.total_base;
        response->bytes_written = state.written;

        if (state.err) {
            if (response->err_msg == NULL) {
                gh_client_set_error(response,
                                    "error: download range/write failure");
            }
            break;
        }

        if (allow_resume && fp != NULL &&
            response->resp_code == 416 && state.remote_total >= 0) {
            if (state.total_base == state.remote_total) {
                state.complete = 1;
            } else if (state.total_base > state.remote_total) {
                if (attempt >= max_attempts) {
                    gh_client_set_error(response,
                                        "error: destination larger than remote");
                    break;
                }
                if (fflush(fp) != 0 ||
                    ftruncate(fileno(fp), 0) != 0 ||
                    fseeko(fp, 0, SEEK_SET) != 0) {
                    gh_client_set_error(response,
                                        "error: cannot truncate destination");
                    break;
                }
                start = 0;
                client->xfer_offset = 0;
                continue;
            }
        }

        if (state.complete) {
            gh_client_clear_error(response);
            response->resp_code = 200;
            response->resume_from = state.total_base;
            response->bytes_written = 0;
            response->size = (size_t)state.total_base;
            break;
        }

        if (res == CURLE_OK &&
            (response->resp_code == 200 || response->resp_code == 206)) {
            response->size = (size_t)(state.total_base + state.written);
            response->resume_from = state.total_base;
            response->bytes_written = state.written;
            break;
        }

        if (!allow_resume || attempt >= max_attempts ||
            !gh_retryable(res, response->resp_code)) {
            break;
        }

        if (fflush(fp) != 0) {
            gh_client_set_error(response, "error: cannot flush destination");
            break;
        }
        off_t pos = ftello(fp);
        if (pos < 0) {
            gh_client_set_error(response, "error: cannot position destination");
            break;
        }
        start = (int64_t)pos;

        int delay = gh_retry_delay_ms(response, attempt, base_ms, max_ms);
        gh_sleep_ms(delay);
    }

    return response;
}

static gh_client_response_t*
gh_client_download_to_path(gh_client_t *client, const char *url,
                           const gh_client_download_opts_t *opts,
                           int include_token)
{
    if (opts == NULL || opts->dest_path == NULL || opts->dest_path[0] == '\0') {
        return gh_client_error_response("error: dest_path arg is NULL");
    }

    if (client == NULL) {
        return gh_client_error_response("error: client is NULL");
    }

    if (include_token) {
        if (!gh_url_is_api(url)) {
            return gh_client_error_response(
                "error: url must be an api.github.com URL");
        }
    } else if (!gh_url_is_https(url)) {
        return gh_client_error_response("error: url must be an https URL");
    }

    int resume = opts->resume;
    int64_t start = 0;
    FILE *fp = NULL;

    if (resume) {
        struct stat sb;
        if (stat(opts->dest_path, &sb) == 0 && sb.st_size > 0) {
            start = (int64_t)sb.st_size;
            fp = fopen(opts->dest_path, "r+b");
            if (fp != NULL && fseeko(fp, 0, SEEK_END) != 0) {
                fclose(fp);
                fp = NULL;
            }
        }
    }

    if (fp == NULL) {
        start = 0;
        fp = fopen(opts->dest_path, "wb");
    }

    if (fp == NULL) {
        return gh_client_error_response("error: cannot open destination file");
    }

    gh_client_response_t *response = gh_client_download_stream(
        client, url, opts, gh_file_write, fp, fp, start, 1, include_token);
    fclose(fp);
    return response;
}

gh_client_response_t*
gh_client_download_to_file(gh_client_t *client, const char *url,
                           const gh_client_download_opts_t *opts)
{
    return gh_client_download_to_path(client, url, opts, 1);
}

gh_client_response_t*
gh_client_download_public(gh_client_t *client, const char *url,
                          const gh_client_download_opts_t *opts)
{
    return gh_client_download_to_path(client, url, opts, 0);
}

gh_client_response_t*
gh_client_repo_archive_download_web(gh_client_t *client, const char *owner,
                                    const char *repo, const char *ref,
                                    int ref_kind, int format,
                                    const gh_client_download_opts_t *opts)
{
    if (client == NULL || owner == NULL || repo == NULL ||
        ref == NULL || ref[0] == '\0') {
        return gh_client_error_response(
            "error: owner/repo/ref/client is NULL");
    }

    const char *prefix = NULL;
    if (ref_kind == GH_ARCHIVE_REF_BRANCH) {
        prefix = "refs/heads/";
    } else if (ref_kind == GH_ARCHIVE_REF_TAG) {
        prefix = "refs/tags/";
    } else if (ref_kind != GH_ARCHIVE_REF_COMMIT) {
        return gh_client_error_response("error: invalid archive ref kind");
    }

    char *encoded_ref = gh_client_url_encode_path(ref);
    if (encoded_ref == NULL) {
        return gh_client_error_response("error: unable to encode ref");
    }

    const char *ext = format == GH_ARCHIVE_ZIPBALL ? "zip" : "tar.gz";
    char url[DEFAULT_URL_SIZE];
    int written;
    if (prefix != NULL) {
        written = snprintf(url, sizeof(url),
            "https://github.com/%s/%s/archive/%s%s.%s",
            owner, repo, prefix, encoded_ref, ext);
    } else {
        written = snprintf(url, sizeof(url),
            "https://github.com/%s/%s/archive/%s.%s",
            owner, repo, encoded_ref, ext);
    }
    free(encoded_ref);

    if (written < 0 || (size_t)written >= sizeof(url)) {
        return gh_client_error_response("error: url too long");
    }

    return gh_client_download_public(client, url, opts);
}

gh_client_response_t*
gh_client_repo_contents_download_web(gh_client_t *client, const char *owner,
                                     const char *repo, const char *path,
                                     const char *ref,
                                     const gh_client_download_opts_t *opts)
{
    if (client == NULL || owner == NULL || repo == NULL ||
        path == NULL || ref == NULL || ref[0] == '\0') {
        return gh_client_error_response(
            "error: owner/repo/path/ref/client is NULL");
    }

    char *encoded_path = gh_client_url_encode_path(path);
    char *encoded_ref = gh_client_url_encode_path(ref);
    if (encoded_path == NULL || encoded_ref == NULL) {
        free(encoded_path);
        free(encoded_ref);
        return gh_client_error_response("error: unable to encode path/ref");
    }

    char url[DEFAULT_URL_SIZE];
    int written = snprintf(url, sizeof(url),
        "https://raw.githubusercontent.com/%s/%s/%s/%s",
        owner, repo, encoded_ref, encoded_path);
    free(encoded_path);
    free(encoded_ref);

    if (written < 0 || (size_t)written >= sizeof(url)) {
        return gh_client_error_response("error: url too long");
    }

    return gh_client_download_public(client, url, opts);
}

static gh_client_response_t*
gh_client_repo_commit_file_download_web(gh_client_t *client, const char *owner,
                                        const char *repo, const char *sha,
                                        const char *ext,
                                        const gh_client_download_opts_t *opts)
{
    if (client == NULL || owner == NULL || repo == NULL ||
        sha == NULL || sha[0] == '\0') {
        return gh_client_error_response(
            "error: owner/repo/sha/client is NULL");
    }

    char *encoded_sha = gh_client_url_encode_segment(sha);
    if (encoded_sha == NULL) {
        return gh_client_error_response("error: unable to encode sha");
    }

    char url[DEFAULT_URL_SIZE];
    int written = snprintf(url, sizeof(url),
        "https://github.com/%s/%s/commit/%s.%s",
        owner, repo, encoded_sha, ext);
    free(encoded_sha);

    if (written < 0 || (size_t)written >= sizeof(url)) {
        return gh_client_error_response("error: url too long");
    }

    return gh_client_download_public(client, url, opts);
}

gh_client_response_t*
gh_client_repo_commit_diff_download_web(gh_client_t *client,
                                        const char *owner, const char *repo,
                                        const char *sha,
                                        const gh_client_download_opts_t *opts)
{
    return gh_client_repo_commit_file_download_web(
        client, owner, repo, sha, "diff", opts);
}

gh_client_response_t*
gh_client_repo_commit_patch_download_web(gh_client_t *client,
                                         const char *owner, const char *repo,
                                         const char *sha,
                                         const gh_client_download_opts_t *opts)
{
    return gh_client_repo_commit_file_download_web(
        client, owner, repo, sha, "patch", opts);
}

static gh_client_response_t*
gh_client_repo_compare_file_download_web(gh_client_t *client,
                                         const char *owner, const char *repo,
                                         const char *base, const char *head,
                                         const char *ext,
                                         const gh_client_download_opts_t *opts)
{
    if (client == NULL || owner == NULL || repo == NULL ||
        base == NULL || head == NULL ||
        base[0] == '\0' || head[0] == '\0') {
        return gh_client_error_response(
            "error: owner/repo/base/head/client is NULL");
    }

    char *encoded_base = gh_client_url_encode_path(base);
    char *encoded_head = gh_client_url_encode_path(head);
    if (encoded_base == NULL || encoded_head == NULL) {
        free(encoded_base);
        free(encoded_head);
        return gh_client_error_response("error: unable to encode base/head");
    }

    char url[DEFAULT_URL_SIZE];
    int written = snprintf(url, sizeof(url),
        "https://github.com/%s/%s/compare/%s...%s.%s",
        owner, repo, encoded_base, encoded_head, ext);
    free(encoded_base);
    free(encoded_head);

    if (written < 0 || (size_t)written >= sizeof(url)) {
        return gh_client_error_response("error: url too long");
    }

    return gh_client_download_public(client, url, opts);
}

gh_client_response_t*
gh_client_repo_compare_diff_download_web(gh_client_t *client,
                                         const char *owner, const char *repo,
                                         const char *base, const char *head,
                                         int patch,
                                         const gh_client_download_opts_t *opts)
{
    return gh_client_repo_compare_file_download_web(
        client, owner, repo, base, head, patch ? "patch" : "diff", opts);
}

static gh_client_response_t*
gh_client_repo_pull_request_file_download_web(gh_client_t *client,
    const char *owner, const char *repo, unsigned int number,
    const char *ext, const gh_client_download_opts_t *opts)
{
    if (client == NULL || owner == NULL || repo == NULL || number == 0) {
        return gh_client_error_response(
            "error: owner/repo/number/client is NULL");
    }

    char url[DEFAULT_URL_SIZE];
    int written = snprintf(url, sizeof(url),
        "https://github.com/%s/%s/pull/%u.%s",
        owner, repo, number, ext);

    if (written < 0 || (size_t)written >= sizeof(url)) {
        return gh_client_error_response("error: url too long");
    }

    return gh_client_download_public(client, url, opts);
}

gh_client_response_t*
gh_client_repo_pull_request_diff_download_web(gh_client_t *client,
    const char *owner, const char *repo, unsigned int number,
    int patch, const gh_client_download_opts_t *opts)
{
    return gh_client_repo_pull_request_file_download_web(
        client, owner, repo, number, patch ? "patch" : "diff", opts);
}

gh_client_response_t*
gh_client_repo_release_asset_download_web(gh_client_t *client,
    const char *owner, const char *repo, const char *tag,
    const char *asset_name, const gh_client_download_opts_t *opts)
{
    if (client == NULL || owner == NULL || repo == NULL ||
        asset_name == NULL || asset_name[0] == '\0') {
        return gh_client_error_response(
            "error: owner/repo/asset_name/client is NULL");
    }

    char *encoded_name = gh_client_url_encode_segment(asset_name);
    if (encoded_name == NULL) {
        return gh_client_error_response("error: unable to encode asset name");
    }

    char url[DEFAULT_URL_SIZE];
    int written;
    if (tag == NULL || tag[0] == '\0') {
        written = snprintf(url, sizeof(url),
            "https://github.com/%s/%s/releases/latest/download/%s",
            owner, repo, encoded_name);
    } else {
        char *encoded_tag = gh_client_url_encode_path(tag);
        if (encoded_tag == NULL) {
            free(encoded_name);
            return gh_client_error_response("error: unable to encode tag");
        }
        written = snprintf(url, sizeof(url),
            "https://github.com/%s/%s/releases/download/%s/%s",
            owner, repo, encoded_tag, encoded_name);
        free(encoded_tag);
    }
    free(encoded_name);

    if (written < 0 || (size_t)written >= sizeof(url)) {
        return gh_client_error_response("error: url too long");
    }

    return gh_client_download_public(client, url, opts);
}

gh_client_response_t*
gh_client_download_to_sink(gh_client_t *client, const char *url,
                           const gh_client_sink_t *sink,
                           const gh_client_download_opts_t *opts)
{
    gh_client_response_t *response = gh_client_response_new();
    if (response == NULL) {
        return NULL;
    }

    if (client == NULL) {
        gh_client_set_error(response, "error: client is NULL");
        return response;
    }

    if (!gh_url_is_api(url)) {
        gh_client_set_error(response,
                            "error: url must be an api.github.com URL");
        return response;
    }

    if (sink == NULL || sink->write == NULL) {
        gh_client_set_error(response, "error: sink or sink->write is NULL");
        return response;
    }

    gh_client_response_free(response);

    gh_client_download_opts_t local = {0};
    if (opts != NULL) {
        local = *opts;
    }
    local.resume = 0;

    return gh_client_download_stream(client, url, &local, sink->write,
                                     sink->userdata, NULL, 0, 0, 1);
}

static int
gh_build_repo_url(char *url, size_t url_size, const char *owner,
                  const char *repo, const char *suffix)
{
    int written = snprintf(url, url_size, "%s%s/%s%s", GH_API_REPO_URL,
                           owner, repo, suffix);
    return (written >= 0 && (size_t)written < url_size) ? 0 : -1;
}

gh_client_response_t*
gh_client_repo_release_asset_download(gh_client_t *client, const char *owner,
                                      const char *repo, unsigned int asset_id,
                                      const gh_client_download_opts_t *opts)
{
    gh_client_response_t *response = gh_client_response_new();
    if (response == NULL) {
        return NULL;
    }

    if (client == NULL || owner == NULL || repo == NULL) {
        gh_client_set_error(response, "error: owner/repo/client is NULL");
        return response;
    }

    char url[DEFAULT_URL_SIZE];
    char suffix[DEFAULT_URL_SIZE];
    snprintf(suffix, sizeof(suffix), "/releases/assets/%u", asset_id);
    if (gh_build_repo_url(url, sizeof(url), owner, repo, suffix) != 0) {
        gh_client_set_error(response, "error: url too long");
        return response;
    }

    gh_client_download_opts_t local = {0};
    if (opts != NULL) {
        local = *opts;
    }
    local.accept = "application/octet-stream";

    gh_client_response_free(response);
    return gh_client_download_to_file(client, url, &local);
}

gh_client_response_t*
gh_client_repo_archive_download(gh_client_t *client, const char *owner,
                                const char *repo, const char *ref,
                                int format,
                                const gh_client_download_opts_t *opts)
{
    gh_client_response_t *response = gh_client_response_new();
    if (response == NULL) {
        return NULL;
    }

    if (client == NULL || owner == NULL || repo == NULL) {
        gh_client_set_error(response, "error: owner/repo/client is NULL");
        return response;
    }

    char encoded_ref[DEFAULT_URL_SIZE];
    const char *encoded = "";
    if (ref != NULL && ref[0] != '\0') {
        char *tmp = gh_client_url_encode_path(ref);
        if (tmp == NULL) {
            gh_client_set_error(response, "error: unable to encode ref");
            return response;
        }
        snprintf(encoded_ref, sizeof(encoded_ref), "%s", tmp);
        free(tmp);
        encoded = encoded_ref;
    }

    char url[DEFAULT_URL_SIZE];
    char suffix[DEFAULT_URL_SIZE];
    const char *kind = format == GH_ARCHIVE_ZIPBALL ? "zipball" : "tarball";
    int suffix_len = 0;
    if (encoded[0] != '\0') {
        suffix_len = snprintf(suffix, sizeof(suffix), "/%s/%s", kind, encoded);
    } else {
        suffix_len = snprintf(suffix, sizeof(suffix), "/%s", kind);
    }
    if (suffix_len < 0 || (size_t)suffix_len >= sizeof(suffix)) {
        gh_client_set_error(response, "error: url too long");
        return response;
    }
    if (gh_build_repo_url(url, sizeof(url), owner, repo, suffix) != 0) {
        gh_client_set_error(response, "error: url too long");
        return response;
    }

    gh_client_download_opts_t local = {0};
    if (opts != NULL) {
        local = *opts;
    }
    local.accept = "application/vnd.github+json";

    gh_client_response_free(response);
    return gh_client_download_to_file(client, url, &local);
}

gh_client_response_t*
gh_client_repo_git_blob_download(gh_client_t *client, const char *owner,
                                 const char *repo, const char *sha,
                                 const gh_client_download_opts_t *opts)
{
    gh_client_response_t *response = gh_client_response_new();
    if (response == NULL) {
        return NULL;
    }

    if (client == NULL || owner == NULL || repo == NULL || sha == NULL) {
        gh_client_set_error(response,
                            "error: owner/repo/sha/client is NULL");
        return response;
    }

    char url[DEFAULT_URL_SIZE];
    char suffix[DEFAULT_URL_SIZE];
    int suffix_len = snprintf(suffix, sizeof(suffix), "/git/blobs/%s", sha);
    if (suffix_len < 0 || (size_t)suffix_len >= sizeof(suffix)) {
        gh_client_set_error(response, "error: url too long");
        return response;
    }
    if (gh_build_repo_url(url, sizeof(url), owner, repo, suffix) != 0) {
        gh_client_set_error(response, "error: url too long");
        return response;
    }

    gh_client_download_opts_t local = {0};
    if (opts != NULL) {
        local = *opts;
    }
    local.accept = "application/vnd.github.raw+json";

    gh_client_response_free(response);
    return gh_client_download_to_file(client, url, &local);
}

gh_client_response_t*
gh_client_repo_commit_diff_download(gh_client_t *client, const char *owner,
                                    const char *repo, const char *ref,
                                    const gh_client_download_opts_t *opts)
{
    gh_client_response_t *response = gh_client_response_new();
    if (response == NULL) {
        return NULL;
    }

    if (client == NULL || owner == NULL || repo == NULL || ref == NULL) {
        gh_client_set_error(response,
                            "error: owner/repo/ref/client is NULL");
        return response;
    }

    char encoded_ref[DEFAULT_URL_SIZE];
    char *tmp = gh_client_url_encode_path(ref);
    if (tmp == NULL) {
        gh_client_set_error(response, "error: unable to encode ref");
        return response;
    }
    snprintf(encoded_ref, sizeof(encoded_ref), "%s", tmp);
    free(tmp);

    char url[DEFAULT_URL_SIZE];
    char suffix[DEFAULT_URL_SIZE];
    int suffix_len = snprintf(suffix, sizeof(suffix), "/commits/%s", encoded_ref);
    if (suffix_len < 0 || (size_t)suffix_len >= sizeof(suffix)) {
        gh_client_set_error(response, "error: url too long");
        return response;
    }
    if (gh_build_repo_url(url, sizeof(url), owner, repo, suffix) != 0) {
        gh_client_set_error(response, "error: url too long");
        return response;
    }

    gh_client_download_opts_t local = {0};
    if (opts != NULL) {
        local = *opts;
    }
    local.accept = "application/vnd.github.diff";

    gh_client_response_free(response);
    return gh_client_download_to_file(client, url, &local);
}

gh_client_response_t*
gh_client_repo_commit_patch_download(gh_client_t *client, const char *owner,
                                     const char *repo, const char *ref,
                                     const gh_client_download_opts_t *opts)
{
    gh_client_response_t *response = gh_client_response_new();
    if (response == NULL) {
        return NULL;
    }

    if (client == NULL || owner == NULL || repo == NULL || ref == NULL) {
        gh_client_set_error(response,
                            "error: owner/repo/ref/client is NULL");
        return response;
    }

    char encoded_ref[DEFAULT_URL_SIZE];
    char *tmp = gh_client_url_encode_path(ref);
    if (tmp == NULL) {
        gh_client_set_error(response, "error: unable to encode ref");
        return response;
    }
    snprintf(encoded_ref, sizeof(encoded_ref), "%s", tmp);
    free(tmp);

    char url[DEFAULT_URL_SIZE];
    char suffix[DEFAULT_URL_SIZE];
    int suffix_len = snprintf(suffix, sizeof(suffix), "/commits/%s", encoded_ref);
    if (suffix_len < 0 || (size_t)suffix_len >= sizeof(suffix)) {
        gh_client_set_error(response, "error: url too long");
        return response;
    }
    if (gh_build_repo_url(url, sizeof(url), owner, repo, suffix) != 0) {
        gh_client_set_error(response, "error: url too long");
        return response;
    }

    gh_client_download_opts_t local = {0};
    if (opts != NULL) {
        local = *opts;
    }
    local.accept = "application/vnd.github.patch";

    gh_client_response_free(response);
    return gh_client_download_to_file(client, url, &local);
}

gh_client_response_t*
gh_client_repo_contents_download(gh_client_t *client, const char *owner,
                                 const char *repo, const char *path,
                                 const char *ref,
                                 const gh_client_download_opts_t *opts)
{
    gh_client_response_t *response = gh_client_response_new();
    if (response == NULL) {
        return NULL;
    }

    if (client == NULL || owner == NULL || repo == NULL || path == NULL) {
        gh_client_set_error(response,
                            "error: owner/repo/path/client is NULL");
        return response;
    }

    char *encoded_path = gh_client_url_encode_path(path);
    if (encoded_path == NULL) {
        gh_client_set_error(response, "error: unable to encode path");
        return response;
    }

    char url[DEFAULT_URL_SIZE];
    int written = snprintf(url, sizeof(url), "%s%s/%s/contents/%s",
                           GH_API_REPO_URL, owner, repo, encoded_path);
    free(encoded_path);
    if (written < 0 || (size_t)written >= sizeof(url)) {
        gh_client_set_error(response, "error: url too long");
        return response;
    }

    if (ref != NULL && ref[0] != '\0') {
        char *encoded_ref = gh_client_url_encode_path(ref);
        if (encoded_ref == NULL) {
            gh_client_set_error(response, "error: unable to encode ref");
            return response;
        }
        size_t used = (size_t)written;
        written = snprintf(url + used, sizeof(url) - used, "?ref=%s",
                           encoded_ref);
        free(encoded_ref);
        if (written < 0 || (size_t)written >= sizeof(url) - used) {
            gh_client_set_error(response, "error: url too long");
            return response;
        }
    }

    gh_client_download_opts_t local = {0};
    if (opts != NULL) {
        local = *opts;
    }
    local.accept = "application/vnd.github.raw+json";

    gh_client_response_free(response);
    return gh_client_download_to_file(client, url, &local);
}

gh_client_response_t*
gh_client_octocat_says(gh_client_t *client)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();
    struct curl_slist *chunk = NULL;
    
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[GH_MAX_URL_LEN] = GH_API_BASE_URL "/octocat";
    gh_set_basic_curl_config(client, curl, chunk, url, response);

    curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 1L);
    curl_easy_setopt(curl, CURLOPT_HTTPHEADER, chunk);
    curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, cb);
    curl_easy_setopt(curl, CURLOPT_WRITEDATA, (void*)response);

    CURLcode res = curl_easy_perform(curl);

    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_list_by_org_name(gh_client_t *client, const char *owner,
                                const gh_client_req_list_opts_t *opts)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();
    
    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = {0};

    if (opts != NULL && opts->per_page > 30) {
        strcpy(url, GH_API_ORGS_URL);
        strcat(url, "/");
        strcat(url, owner);
        strcat(url, "/repos");

        char pp_val[11] = {0};
        sprintf(pp_val, "%d", opts->per_page);
        strcat(url, "?per_page=");
        strcat(url, pp_val);
    } else if (opts != NULL && opts->page_url != NULL) {
        strcpy(url, opts->page_url);
    } else {
        strcpy(url, GH_API_ORGS_URL);
        strcat(url, "/");
        strcat(url, owner);
        strcat(url, "/repos");
    }

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    
    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_get(gh_client_t *client, const char *owner, const char *repo,
                           const gh_client_req_list_opts_t *opts)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();
    
    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = {0};

    if (opts != NULL && opts->per_page > 30) {
        strcpy(url, GH_API_REPO_URL);
        strcat(url, owner);
        strcat(url, "/");
        strcat(url, repo);

        char pp_val[11] = {0};
        sprintf(pp_val, "%d", opts->per_page);
        strcat(url, "?per_page=");
        strcat(url, pp_val);
    } else if (opts != NULL && opts->page_url != NULL) {
        strcpy(url, opts->page_url);
    } else {
        strcpy(url, GH_API_REPO_URL);
        strcat(url, owner);
        strcat(url, "/");
        strcat(url, repo);
    }

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    
    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

static int
gh_client_search_append_params(char *url, size_t cap, size_t *used,
                               const gh_client_search_repositories_opts_t *opts)
{
    if (opts == NULL) {
        return 0;
    }
    if (opts->sort != NULL && opts->sort[0] != '\0') {
        int n = snprintf(url + *used, cap - *used, "&sort=%s", opts->sort);
        if (n < 0 || (size_t)n >= cap - *used) {
            return -1;
        }
        *used += (size_t)n;
    }
    if (opts->order != NULL && opts->order[0] != '\0') {
        int n = snprintf(url + *used, cap - *used, "&order=%s", opts->order);
        if (n < 0 || (size_t)n >= cap - *used) {
            return -1;
        }
        *used += (size_t)n;
    }
    if (opts->per_page > 0) {
        int n = snprintf(url + *used, cap - *used, "&per_page=%u", opts->per_page);
        if (n < 0 || (size_t)n >= cap - *used) {
            return -1;
        }
        *used += (size_t)n;
    }
    if (opts->page > 0) {
        int n = snprintf(url + *used, cap - *used, "&page=%u", opts->page);
        if (n < 0 || (size_t)n >= cap - *used) {
            return -1;
        }
        *used += (size_t)n;
    }
    return 0;
}

static gh_client_response_t*
gh_client_search_repositories_impl(gh_client_t *client, const char *query,
                                   const gh_client_search_repositories_opts_t *opts,
                                   int include_token)
{
    if (client == NULL || client->curl == NULL) {
        return gh_client_error_response("error: client is NULL");
    }
    if (query == NULL || query[0] == '\0') {
        return gh_client_error_response("error: query arg is NULL or empty");
    }
    if (opts != NULL && opts->per_page > GH_CLIENT_PER_PAGE_MAX) {
        return gh_client_error_response("error: per_page must be <= 100");
    }

    char *encoded = gh_client_url_encode_segment(query);
    if (encoded == NULL) {
        return gh_client_error_response("error: unable to encode query");
    }

    char url[DEFAULT_URL_SIZE] = {0};
    int written = snprintf(url, sizeof(url), "%s?q=%s",
                           GH_API_SEARCH_REPOS_URL, encoded);
    free(encoded);
    if (written < 0 || (size_t)written >= sizeof(url)) {
        return gh_client_error_response("error: search query too long");
    }
    size_t used = (size_t)written;
    if (gh_client_search_append_params(url, sizeof(url), &used, opts) != 0) {
        return gh_client_error_response("error: search query too long");
    }

    gh_client_response_t *response = gh_client_response_new();
    if (response == NULL) {
        return NULL;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    if (include_token && client->token_header != NULL) {
        chunk = curl_slist_append(chunk, client->token_header);
    }
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    gh_set_basic_curl_config(client, client->curl, chunk, url, response);
    curl_easy_setopt(client->curl, CURLOPT_FOLLOWLOCATION, 1L);
    CURLcode res = curl_easy_perform(client->curl);
    return gh_client_finish(client->curl, response, res, chunk);
}

gh_client_response_t*
gh_client_search_repositories(gh_client_t *client, const char *query,
                              const gh_client_search_repositories_opts_t *opts)
{
    return gh_client_search_repositories_impl(client, query, opts, 1);
}

gh_client_response_t*
gh_client_search_repositories_public(const char *query,
                                     const gh_client_search_repositories_opts_t *opts)
{
    gh_client_t client;
    memset(&client, 0, sizeof(client));
    client.curl = curl_easy_init();
    if (client.curl == NULL) {
        return gh_client_error_response("error: unable to initialize curl");
    }
    char user_agent[] = "User-Agent: bd-gh-c-lib";
    client.user_agent = user_agent;
    gh_client_response_t *response = gh_client_search_repositories_impl(&client, query, opts, 0);
    curl_easy_cleanup(client.curl);
    return response;
}

gh_client_response_t*
gh_client_repo_release_asset_update(gh_client_t *client, const char *owner, const char *repo,
                                  const unsigned int asset_id,
                                  const char *data)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/releases/assets/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", asset_id);
    strcat(url, id_val);

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "PATCH");
    curl_easy_setopt(curl, CURLOPT_POSTFIELDSIZE, strlen(data));
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_release_asset_delete(gh_client_t *client, const char *owner, const char *repo,
                                 const unsigned int asset_id)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/releases/assets/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", asset_id);
    strcat(url, id_val);

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "DELETE");

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_release_asset_upload_ex(gh_client_t *client,
                                       const char *upload_url,
                                       const char *name, const char *label,
                                       const char *file_path,
                                       const gh_client_upload_opts_t *opts)
{
    gh_client_response_t *response = gh_client_response_new();
    if (response == NULL) {
        return NULL;
    }

    if (client == NULL) {
        gh_client_set_error(response, "error: client is NULL");
        return response;
    }

    if (upload_url == NULL) {
        gh_client_set_error(response, "error: upload_url arg is NULL");
        return response;
    }

    if (file_path == NULL) {
        gh_client_set_error(response, "error: file_path arg is NULL");
        return response;
    }

    FILE *fp = fopen(file_path, "rb");
    if (fp == NULL) {
        gh_client_set_error(response, "error: cannot read file");
        return response;
    }

    if (fseeko(fp, 0, SEEK_END) != 0) {
        fclose(fp);
        gh_client_set_error(response, "error: cannot read file");
        return response;
    }

    off_t file_size = ftello(fp);
    if (file_size < 0 || fseeko(fp, 0, SEEK_SET) != 0) {
        fclose(fp);
        gh_client_set_error(response, "error: cannot read file");
        return response;
    }

    char url[DEFAULT_URL_SIZE] = {0};
    char *encoded_name = NULL;
    char *encoded_label = NULL;
    int written = 0;

    if (name != NULL) {
        encoded_name = gh_client_url_encode_path(name);
        if (encoded_name == NULL) {
            fclose(fp);
            gh_client_set_error(response, "error: unable to encode asset name");
            return response;
        }
    }

    if (label != NULL && label[0] != '\0') {
        encoded_label = gh_client_url_encode_path(label);
        if (encoded_label == NULL) {
            free(encoded_name);
            fclose(fp);
            gh_client_set_error(response, "error: unable to encode asset label");
            return response;
        }
    }

    char base_url[DEFAULT_URL_SIZE];
    int base_len = snprintf(base_url, sizeof(base_url), "%s", upload_url);
    if (base_len < 0 || (size_t)base_len >= sizeof(base_url)) {
        free(encoded_name);
        free(encoded_label);
        fclose(fp);
        gh_client_set_error(response, "error: upload url too long");
        return response;
    }

    /* The API returns upload_url with a URI template such as
     * ".../assets{?name,label}". Drop it before appending the parameters. */
    char *uri_template = strchr(base_url, '{');
    if (uri_template != NULL) {
        *uri_template = '\0';
    }

    written = snprintf(url, sizeof(url), "%s%sname=%s", base_url,
                       strchr(base_url, '?') == NULL ? "?" : "&",
                       encoded_name != NULL ? encoded_name : "");
    if (written < 0 || (size_t)written >= sizeof(url)) {
        free(encoded_name);
        free(encoded_label);
        fclose(fp);
        gh_client_set_error(response, "error: upload url too long");
        return response;
    }

    if (encoded_label != NULL) {
        size_t used = (size_t)written;
        written = snprintf(url + used, sizeof(url) - used, "&label=%s", encoded_label);
        if (written < 0 || (size_t)written >= sizeof(url) - used) {
            free(encoded_name);
            free(encoded_label);
            fclose(fp);
            gh_client_set_error(response, "error: upload url too long");
            return response;
        }
    }

    free(encoded_name);
    free(encoded_label);

    int max_attempts = GH_DEFAULT_ATTEMPTS;
    int base_ms = GH_DEFAULT_RETRY_BASE_MS;
    int max_ms = GH_DEFAULT_RETRY_MAX_MS;
    gh_retry_defaults(opts != NULL ? &opts->retry : NULL,
                      &max_attempts, &base_ms, &max_ms);

    CURLcode res = CURLE_OK;

    for (int attempt = 1; attempt <= max_attempts; attempt++) {
        if (fseeko(fp, 0, SEEK_SET) != 0) {
            gh_client_set_error(response, "error: cannot rewind file");
            break;
        }

        gh_client_response_reset(response);

        struct curl_slist *chunk = NULL;
        chunk = curl_slist_append(chunk, client->token_header);
        chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
        chunk = curl_slist_append(chunk, client->user_agent);
        chunk = curl_slist_append(chunk, "Content-Type: application/octet-stream");

        client->xfer_direction = GH_PROGRESS_UPLOAD;
        client->xfer_offset = 0;
        client->xfer_attempt = attempt;
        client->xfer_max_attempts = max_attempts;

        gh_set_common_curl_config(client, client->curl, chunk, url);
        if (attempt > 1) {
            curl_easy_setopt(client->curl, CURLOPT_FRESH_CONNECT, 1L);
        }
        curl_easy_setopt(client->curl, CURLOPT_POST, 1L);
        curl_easy_setopt(client->curl, CURLOPT_POSTFIELDSIZE_LARGE,
                         (curl_off_t)file_size);
        curl_easy_setopt(client->curl, CURLOPT_READFUNCTION, gh_read_file_cb);
        curl_easy_setopt(client->curl, CURLOPT_READDATA, (void*)fp);
        curl_easy_setopt(client->curl, CURLOPT_SEEKFUNCTION, gh_seek_file_cb);
        curl_easy_setopt(client->curl, CURLOPT_SEEKDATA, (void*)fp);

        res = curl_easy_perform(client->curl);
        gh_client_finish(client->curl, response, res, chunk);

        if (res == CURLE_OK && response->resp_code >= 200 &&
            response->resp_code < 300) {
            response->resume_from = 0;
            response->bytes_written = (int64_t)file_size;
            break;
        }

        if (attempt >= max_attempts ||
            !gh_retryable(res, response->resp_code)) {
            break;
        }

        int delay = gh_retry_delay_ms(response, attempt, base_ms, max_ms);
        gh_sleep_ms(delay);
    }

    fclose(fp);
    return response;
}

gh_client_response_t*
gh_client_repo_release_asset_upload(gh_client_t *client, const char *upload_url, const char *name,
                                 const char *label, const char *file_path)
{
    return gh_client_repo_release_asset_upload_ex(client, upload_url, name, label,
                                                  file_path, NULL);
}

gh_client_response_t*
gh_client_repo_create(gh_client_t *client, const char *owner, const char *data)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (data == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: data arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_ORGS_URL;
    strcat(url, "/");
    strcat(url, owner);
    strcat(url, "/repos");

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);

    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_create_personal(gh_client_t *client, const char *data)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (data == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: data arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_USER_URL "/repos";

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);

    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_create_from_template(gh_client_t *client, const char *template_owner,
                                    const char *template_repo,
                                    const char *data)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (template_owner == NULL) {
        response->err_msg = calloc(34, sizeof(char));
        strcpy(response->err_msg, "error: template_owner arg is NULL");
        return response;
    }

    if (template_repo == NULL) {
        response->err_msg = calloc(33, sizeof(char));
        strcpy(response->err_msg, "error: template_repo arg is NULL");
        return response;
    }

    if (data == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: data arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, template_owner);
    strcat(url, "/");
    strcat(url, template_repo);
    strcat(url, "/generate");

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);

    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_update(gh_client_t *client, const char *owner, const char *repo, const char *data)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (data == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: data arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "PATCH");
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);

    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_languages_list(gh_client_t *client, const char *owner, const char *repo,
                              const gh_client_req_list_opts_t *opts)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();
    
    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = {0};

    if (opts != NULL && opts->per_page > 30) {
        strcpy(url, GH_API_REPO_URL);
        strcat(url, owner);
        strcat(url, "/");
        strcat(url, repo);
        strcat(url, "/languages");

        char pp_val[11] = {0};
        sprintf(pp_val, "%d", opts->per_page);
        strcat(url, "?per_page=");
        strcat(url, pp_val);
    } else if (opts != NULL && opts->page_url != NULL) {
        strcpy(url, opts->page_url);
    } else {
        strcpy(url, GH_API_REPO_URL);
        strcat(url, owner);
        strcat(url, "/");
        strcat(url, repo);
        strcat(url, "/languages");
    }

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    
    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_delete(gh_client_t *client, const char *owner, const char *repo)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "DELETE");

    CURLcode res = curl_easy_perform(curl);

    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_releases_list(gh_client_t *client, const char *owner, const char *repo,
                            const gh_client_req_list_opts_t *opts)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();
    
    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = {0};

    if (opts != NULL && opts->per_page > 30) {
        strcpy(url, GH_API_REPO_URL);
        strcat(url, owner);
        strcat(url, "/");
        strcat(url, repo);
        strcat(url, "/releases");
        strcat(url, "?per_page=");

        char pp_val[11] = {0};
        sprintf(pp_val, "%d", opts->per_page);
        strcat(url, pp_val);
    } else if (opts != NULL && opts->page_url != NULL) {
        strcpy(url, opts->page_url);
    } else {
        strcpy(url, GH_API_REPO_URL);
        strcat(url, owner);
        strcat(url, "/");
        strcat(url, repo);
        strcat(url, "/releases");
    }

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    
    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_releases_latest(gh_client_t *client, const char *owner, const char *repo)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/releases/latest");

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_releases_latest_public(const char *owner, const char *repo)
{
    if (owner == NULL || owner[0] == '\0') {
        return gh_client_error_response("error: owner arg is NULL or empty");
    }
    if (repo == NULL || repo[0] == '\0') {
        return gh_client_error_response("error: repo arg is NULL or empty");
    }

    char url[DEFAULT_URL_SIZE] = {0};
    int written = snprintf(url, sizeof(url), "%s%s/%s/releases/latest",
                           GH_API_REPO_URL, owner, repo);
    if (written < 0 || (size_t)written >= sizeof(url)) {
        return gh_client_error_response("error: repository path too long");
    }

    gh_client_t client;
    memset(&client, 0, sizeof(client));
    client.curl = curl_easy_init();
    if (client.curl == NULL) {
        return gh_client_error_response("error: unable to initialize curl");
    }
    char user_agent[] = "User-Agent: bd-gh-c-lib";
    client.user_agent = user_agent;

    gh_client_response_t *response = gh_client_response_new();
    if (response == NULL) {
        curl_easy_cleanup(client.curl);
        return NULL;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client.user_agent);

    gh_set_basic_curl_config(&client, client.curl, chunk, url, response);
    curl_easy_setopt(client.curl, CURLOPT_FOLLOWLOCATION, 1L);
    CURLcode res = curl_easy_perform(client.curl);
    gh_client_response_t *result = gh_client_finish(client.curl, response, res, chunk);
    curl_easy_cleanup(client.curl);
    return result;
}

gh_client_response_t*
gh_client_repo_release_by_tag(gh_client_t *client, const char *owner, const char *repo,
                              const char *tag)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/releases/tags/");
    strcat(url, tag);

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_release_by_id(gh_client_t *client, const char *owner, const char *repo,
                             const unsigned int id)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/releases/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", id);
    strcat(url, id_val);

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_release_create(gh_client_t *client, const char *owner, const char *repo,
                              const char *data)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (data == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: data arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/releases");

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);

    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_release_update(gh_client_t *client, const char *owner, const char *repo,
                              const unsigned int id, const char *data)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (data == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: data arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/releases/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", id);
    strcat(url, id_val);

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "PATCH");
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);

    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_release_delete(gh_client_t *client, const char *owner, const char *repo,
                              const unsigned int id)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/releases/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", id);
    strcat(url, id_val);

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "DELETE");

    CURLcode res = curl_easy_perform(curl);

    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_release_gen_notes(gh_client_t *client, const char *owner, const char *repo,
                                 const char *data)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (data == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: data arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/releases/generate-notes");

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_release_assets_list(gh_client_t *client, const char *owner, const char *repo,
                                   const unsigned int id,
                                   const gh_client_req_list_opts_t *opts)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = {0};

    if (opts != NULL && opts->page_url != NULL) {
        strcpy(url, opts->page_url);
    } else {
        strcpy(url, GH_API_REPO_URL);
        strcat(url, owner);
        strcat(url, "/");
        strcat(url, repo);
        strcat(url, "/releases/");

        char id_val[11] = {0};
        sprintf(id_val, "%d", id);
        strcat(url, id_val);
        strcat(url, "/assets");
    }

    if (opts != NULL && opts->page_url == NULL && opts->per_page > 30) {
        strcat(url, "?per_page=");

        char pp_val[11] = {0};
        sprintf(pp_val, "%d", opts->per_page);
        strcat(url, pp_val);
    }

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_release_asset_get(gh_client_t *client, const char *owner, const char *repo,
                                 const unsigned int id)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/releases/assets/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", id);
    strcat(url, id_val);


    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_stargasers_list(gh_client_t *client, const char *owner, const char *repo,
                               const gh_client_commits_list_opts_t *opts)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_STAR_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = {0};

    if (opts != NULL && opts->page_url != NULL) {
        strcpy(url, opts->page_url);
    } else {
        strcpy(url, GH_API_REPO_URL);
        strcat(url, owner);
        strcat(url, "/");
        strcat(url, repo);
        strcat(url, "/stargazers");
    }

    if (opts != NULL && opts->page_url == NULL && opts->per_page > 30) {
        strcat(url, "?per_page=");

        char pp_val[11] = {0};
        sprintf(pp_val, "%d", opts->per_page);
        strcat(url, pp_val);
    }

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_commits_list(gh_client_t *client, const char *owner, const char *repo,
                            const gh_client_commits_list_opts_t *opts)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = {0};
    if (opts != NULL && opts->page_url != NULL) {
        strcpy(url, opts->page_url);
    } else {
        strcpy(url, GH_API_REPO_URL);
        strcat(url, owner);
        strcat(url, "/");
        strcat(url, repo);
        strcat(url, "/commits");
    }

    if (opts != NULL && opts->page_url == NULL) {
        int first_param_set = 0;

        if (opts->sha != NULL) {
            strcat(url, first_param_set ? "&sha=" : "?sha=");
            strcat(url, opts->sha);
            first_param_set = 1;
        }
        if (opts->path != NULL) {
            strcat(url, first_param_set ? "&path=" : "?path=");
            strcat(url, opts->path);
            first_param_set = 1;
        }
        if (opts->author != NULL) {
            strcat(url, first_param_set ? "&author=" : "?author=");
            strcat(url, opts->author);
            first_param_set = 1;
        }
        if (opts->committer != NULL) {
            strcat(url, first_param_set ? "&committer=" : "?committer=");
            strcat(url, opts->committer);
            first_param_set = 1;
        }
        if (opts->since != NULL) {
            strcat(url, first_param_set ? "&since=" : "?since=");
            strcat(url, opts->since);
            first_param_set = 1;
        }
        if (opts->until != NULL) {
            strcat(url, first_param_set ? "&until=" : "?until=");
            strcat(url, opts->until);
            first_param_set = 1;
        }
        if (opts->per_page > 30) {
            char pp_val[11] = {0};
            sprintf(pp_val, "%d", opts->per_page);
            strcat(url, first_param_set ? "&per_page=" : "?per_page=");
            strcat(url, pp_val);
            first_param_set = 1;
        }
    }

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_pr_commits_list(gh_client_t *client, const char *owner, const char *repo,
                               const char *sha,
                               const gh_client_req_list_opts_t *opts)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = {0};
    
    if (opts != NULL && opts->page_url != NULL) {
        strcpy(url, opts->page_url);
    } else {
        strcpy(url, GH_API_REPO_URL);
        strcat(url, owner);
        strcat(url, "/");
        strcat(url, repo);
        strcat(url, "/commits");
        strcat(url, "/");
        strcat(url, sha);
        strcat(url, "/pulls");
    }

    if (opts != NULL && opts->page_url == NULL && opts->per_page > 30) {
        strcat(url, "?per_page=");

        char pp_val[11] = {0};
        sprintf(pp_val, "%d", opts->per_page);
        strcat(url, pp_val);
    }

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_commit_get(gh_client_t *client, const char *owner, const char *repo,
                          const char *sha)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/commits");
    strcat(url, "/");
    strcat(url, sha);

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_commits_compare(gh_client_t *client, const char *owner, const char *repo,
                               const char *base, const char *head)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/compare");
    strcat(url, "/");
    strcat(url, base);
    strcat(url, "...");
    strcat(url, head);

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_branches_list(gh_client_t *client, const char *owner, const char *repo,
                             const gh_client_req_list_opts_t *opts)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = {0};
    
    if (opts != NULL && opts->page_url != NULL) {
        strcpy(url, opts->page_url);
    } else {
        strcpy(url, GH_API_REPO_URL);
        strcat(url, owner);
        strcat(url, "/");
        strcat(url, repo);
        strcat(url, "/branches");
    }

    if (opts != NULL && opts->page_url == NULL && opts->per_page > 30) {
        strcat(url, "?per_page=");

        char pp_val[11] = {0};
        sprintf(pp_val, "%d", opts->per_page);
        strcat(url, pp_val);
    }

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_branch_get(gh_client_t *client, const char *owner, const char *repo,
                          const char *branch)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/branches/");
    strcat(url, branch);

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_branch_rename(gh_client_t *client, const char *owner, const char *repo,
                             const char *branch, const char *data)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (data == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: data arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/branches/");
    strcat(url, branch);
    strcat(url, "/rename");

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_branch_sync_upstream(gh_client_t *client, const char *owner, const char *repo,
                                    const char *data)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (data == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: data arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/merge-upstream");

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_branch_merge(gh_client_t *client, const char *owner, const char *repo,
                            const char *data)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (data == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: data arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/merges");

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

static void
gh_client_set_error(gh_client_response_t *response, const char *msg)
{
    if (response == NULL || msg == NULL) {
        return;
    }

    if (response->err_msg != NULL) {
        free(response->err_msg);
    }

    response->err_msg = calloc(strlen(msg)+1, sizeof(char));
    strcpy(response->err_msg, msg);
}

int
gh_client_response_ok(const gh_client_response_t *response)
{
    if (response == NULL || response->err_msg != NULL) {
        return 0;
    }

    return response->resp_code >= 200 && response->resp_code < 300;
}

static char*
gh_client_json_escape(const char *input)
{
    if (input == NULL) {
        return NULL;
    }

    size_t len = strlen(input);
    char *escaped = calloc((len * 2) + 1, sizeof(char));
    size_t j = 0;

    for (size_t i = 0; i < len; i++) {
        switch (input[i]) {
        case '"':
            escaped[j++] = '\\';
            escaped[j++] = '"';
            break;
        case '\\':
            escaped[j++] = '\\';
            escaped[j++] = '\\';
            break;
        case '\n':
            escaped[j++] = '\\';
            escaped[j++] = 'n';
            break;
        case '\r':
            escaped[j++] = '\\';
            escaped[j++] = 'r';
            break;
        case '\t':
            escaped[j++] = '\\';
            escaped[j++] = 't';
            break;
        default:
            escaped[j++] = input[i];
            break;
        }
    }

    escaped[j] = '\0';

    return escaped;
}

static char*
gh_client_url_encode_ex(const char *input, int preserve_slash)
{
    if (input == NULL) {
        return NULL;
    }

    size_t len = strlen(input);
    char *encoded = calloc((len * 3) + 1, sizeof(char));
    if (encoded == NULL) {
        return NULL;
    }

    static const char hex[] = "0123456789ABCDEF";
    size_t j = 0;

    for (size_t i = 0; i < len; i++) {
        unsigned char c = (unsigned char)input[i];

        if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
            (c >= '0' && c <= '9') || c == '-' || c == '.' ||
            c == '_' || c == '~' || (preserve_slash && c == '/')) {
            encoded[j++] = (char)c;
        } else {
            encoded[j++] = '%';
            encoded[j++] = hex[c >> 4];
            encoded[j++] = hex[c & 0x0F];
        }
    }

    encoded[j] = '\0';

    return encoded;
}

static char*
gh_client_url_encode_path(const char *input)
{
    return gh_client_url_encode_ex(input, 1);
}

static char*
gh_client_url_encode_segment(const char *input)
{
    return gh_client_url_encode_ex(input, 0);
}

static int
gh_client_extract_sha(const char *json, char *out, size_t out_size)
{
    if (json == NULL || out == NULL || out_size == 0) {
        return -1;
    }

    const char *sha = strstr(json, "\"sha\"");
    if (sha == NULL) {
        return -1;
    }

    sha += strlen("\"sha\"");
    while (*sha == ' ' || *sha == '\t' || *sha == '\n' || *sha == '\r') {
        sha++;
    }

    if (*sha != ':') {
        return -1;
    }

    sha++;
    while (*sha == ' ' || *sha == '\t' || *sha == '\n' || *sha == '\r') {
        sha++;
    }

    if (*sha != '"') {
        return -1;
    }

    sha++;
    size_t i = 0;
    while (sha[i] != '\0' && sha[i] != '"' && i < out_size - 1) {
        out[i] = sha[i];
        i++;
    }
    out[i] = '\0';

    if (i == 0) {
        return -1;
    }

    return 0;
}

typedef struct {
    FILE *fp;
    size_t prefix_pos;
    size_t suffix_pos;
    char pending[4];
    size_t pending_len;
    size_t pending_pos;
    unsigned char inbuf[3072];
    size_t inbuf_len;
    size_t inbuf_pos;
    int eof;
    int error;
} gh_b64_upload_t;

static int
gh_b64_seek_cb(void *userdata, curl_off_t offset, int origin)
{
    gh_b64_upload_t *state = (gh_b64_upload_t*)userdata;

    if (origin != SEEK_SET || offset != 0) {
        return CURL_SEEKFUNC_CANTSEEK;
    }

    if (fseeko(state->fp, 0, SEEK_SET) != 0) {
        return CURL_SEEKFUNC_FAIL;
    }

    state->prefix_pos = 0;
    state->suffix_pos = 0;
    state->pending_len = 0;
    state->pending_pos = 0;
    state->inbuf_len = 0;
    state->inbuf_pos = 0;
    state->eof = 0;
    state->error = 0;

    return CURL_SEEKFUNC_OK;
}

/* Produce the next 4 base64 characters. Returns 1 on success, 0 on EOF and
 * -1 on a read error. */
static int
gh_b64_next_group(gh_b64_upload_t *state, char group[4])
{
    static const char table[] =
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

    size_t available = state->inbuf_len - state->inbuf_pos;
    if (available < 3) {
        size_t remainder = available;
        if (remainder > 0) {
            memmove(state->inbuf, state->inbuf + state->inbuf_pos,
                    remainder);
        }
        state->inbuf_len = remainder;
        state->inbuf_pos = 0;

        size_t got = fread(state->inbuf + remainder, 1,
                           sizeof(state->inbuf) - remainder, state->fp);
        state->inbuf_len += got;

        if (got == 0 && ferror(state->fp)) {
            state->error = 1;
            return -1;
        }
        available = state->inbuf_len - state->inbuf_pos;
    }

    if (available == 0) {
        state->eof = 1;
        return 0;
    }

    size_t n = available >= 3 ? 3 : available;
    unsigned char *in = state->inbuf + state->inbuf_pos;
    state->inbuf_pos += n;

    group[0] = table[in[0] >> 2];
    group[1] = table[((in[0] & 0x03) << 4) | (n > 1 ? (in[1] >> 4) : 0)];
    if (n > 1) {
        group[2] = table[((in[1] & 0x0F) << 2) | (n > 2 ? (in[2] >> 6) : 0)];
    } else {
        group[2] = '=';
    }
    if (n > 2) {
        group[3] = table[in[2] & 0x3F];
    } else {
        group[3] = '=';
    }

    if (n < 3) {
        state->eof = 1;
    }

    return 1;
}

static size_t
gh_b64_read_cb(char *buffer, size_t size, size_t nitems, void *userdata)
{
    gh_b64_upload_t *state = (gh_b64_upload_t*)userdata;
    size_t want = size * nitems;
    size_t out = 0;

    if (want == 0) {
        return 0;
    }

    while (out < want && state->pending_pos < state->pending_len) {
        buffer[out++] = state->pending[state->pending_pos++];
    }
    if (state->pending_pos >= state->pending_len) {
        state->pending_len = 0;
        state->pending_pos = 0;
    }

    while (out < want && state->prefix_pos < sizeof(GH_B64_PREFIX) - 1) {
        buffer[out++] = GH_B64_PREFIX[state->prefix_pos++];
    }

    while (out < want && !state->eof) {
        char group[4];
        int rc = gh_b64_next_group(state, group);
        if (rc < 0) {
            return CURL_READFUNC_ABORT;
        }
        if (rc == 0) {
            break;
        }

        size_t copy = want - out;
        if (copy > 4) {
            copy = 4;
        }
        memcpy(buffer + out, group, copy);
        out += copy;

        if (copy < 4) {
            memcpy(state->pending, group + copy, 4 - copy);
            state->pending_len = 4 - copy;
            state->pending_pos = 0;
            break;
        }
    }

    if (state->eof && state->pending_len == 0) {
        while (out < want && state->suffix_pos < sizeof(GH_B64_SUFFIX) - 1) {
            buffer[out++] = GH_B64_SUFFIX[state->suffix_pos++];
        }
    }

    return out;
}

gh_client_response_t*
gh_client_repo_git_blob_create(gh_client_t *client, const char *owner, const char *repo,
                               const char *data)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (data == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: data arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/git/blobs");

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_git_blob_create_from_file(gh_client_t *client, const char *owner,
                                         const char *repo,
                                         const char *file_path,
                                         const gh_client_upload_opts_t *opts)
{
    gh_client_response_t *response = gh_client_response_new();
    if (response == NULL) {
        return NULL;
    }

    if (client == NULL || owner == NULL || repo == NULL || file_path == NULL) {
        gh_client_set_error(response,
                            "error: owner/repo/file_path/client is NULL");
        return response;
    }

    FILE *fp = fopen(file_path, "rb");
    if (fp == NULL) {
        gh_client_set_error(response, "error: cannot read file");
        return response;
    }

    if (fseeko(fp, 0, SEEK_END) != 0) {
        fclose(fp);
        gh_client_set_error(response, "error: cannot read file");
        return response;
    }

    off_t file_size = ftello(fp);
    if (file_size < 0 || fseeko(fp, 0, SEEK_SET) != 0) {
        fclose(fp);
        gh_client_set_error(response, "error: cannot read file");
        return response;
    }

    int64_t b64_len = 4 * (((int64_t)file_size + 2) / 3);
    int64_t body_len = (int64_t)(sizeof(GH_B64_PREFIX) - 1) + b64_len +
                       (int64_t)(sizeof(GH_B64_SUFFIX) - 1);

    char url[DEFAULT_URL_SIZE];
    int written = snprintf(url, sizeof(url), "%s%s/%s/git/blobs",
                           GH_API_REPO_URL, owner, repo);
    if (written < 0 || (size_t)written >= sizeof(url)) {
        fclose(fp);
        gh_client_set_error(response, "error: url too long");
        return response;
    }

    int max_attempts = GH_DEFAULT_ATTEMPTS;
    int base_ms = GH_DEFAULT_RETRY_BASE_MS;
    int max_ms = GH_DEFAULT_RETRY_MAX_MS;
    gh_retry_defaults(opts != NULL ? &opts->retry : NULL,
                      &max_attempts, &base_ms, &max_ms);

    CURLcode res = CURLE_OK;

    for (int attempt = 1; attempt <= max_attempts; attempt++) {
        if (fseeko(fp, 0, SEEK_SET) != 0) {
            gh_client_set_error(response, "error: cannot rewind file");
            break;
        }

        gh_client_response_reset(response);

        struct curl_slist *chunk = NULL;
        chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
        chunk = curl_slist_append(chunk, client->token_header);
        chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
        chunk = curl_slist_append(chunk, client->user_agent);
        chunk = curl_slist_append(chunk, "Content-Type: application/json");

        gh_b64_upload_t state;
        memset(&state, 0, sizeof(state));
        state.fp = fp;

        client->xfer_direction = GH_PROGRESS_UPLOAD;
        client->xfer_offset = 0;
        client->xfer_attempt = attempt;
        client->xfer_max_attempts = max_attempts;

        gh_set_common_curl_config(client, client->curl, chunk, url);
        if (attempt > 1) {
            curl_easy_setopt(client->curl, CURLOPT_FRESH_CONNECT, 1L);
        }
        curl_easy_setopt(client->curl, CURLOPT_POST, 1L);
        curl_easy_setopt(client->curl, CURLOPT_POSTFIELDSIZE_LARGE,
                         (curl_off_t)body_len);
        curl_easy_setopt(client->curl, CURLOPT_READFUNCTION, gh_b64_read_cb);
        curl_easy_setopt(client->curl, CURLOPT_READDATA, (void*)&state);
        curl_easy_setopt(client->curl, CURLOPT_SEEKFUNCTION, gh_b64_seek_cb);
        curl_easy_setopt(client->curl, CURLOPT_SEEKDATA, (void*)&state);

        res = curl_easy_perform(client->curl);
        gh_client_finish(client->curl, response, res, chunk);

        if (state.error) {
            if (response->err_msg == NULL) {
                gh_client_set_error(response, "error: cannot read file");
            }
            break;
        }

        if (res == CURLE_OK && response->resp_code >= 200 &&
            response->resp_code < 300) {
            response->bytes_written = (int64_t)file_size;
            break;
        }

        if (attempt >= max_attempts ||
            !gh_retryable(res, response->resp_code)) {
            break;
        }

        int delay = gh_retry_delay_ms(response, attempt, base_ms, max_ms);
        gh_sleep_ms(delay);
    }

    fclose(fp);
    return response;
}

gh_client_response_t*
gh_client_repo_git_blob_get(gh_client_t *client, const char *owner, const char *repo,
                            const char *sha)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (sha == NULL) {
        response->err_msg = calloc(23, sizeof(char));
        strcpy(response->err_msg, "error: sha arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/git/blobs/");
    strcat(url, sha);

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_git_tree_create(gh_client_t *client, const char *owner, const char *repo,
                               const char *data)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (data == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: data arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/git/trees");

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_git_tree_get(gh_client_t *client, const char *owner, const char *repo,
                            const char *sha, bool recursive)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (sha == NULL) {
        response->err_msg = calloc(23, sizeof(char));
        strcpy(response->err_msg, "error: sha arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/git/trees/");
    strcat(url, sha);

    if (recursive) {
        strcat(url, "?recursive=1");
    }

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_git_commit_create(gh_client_t *client, const char *owner, const char *repo,
                                 const char *data)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (data == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: data arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/git/commits");

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_git_commit_get(gh_client_t *client, const char *owner, const char *repo,
                              const char *sha)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (sha == NULL) {
        response->err_msg = calloc(23, sizeof(char));
        strcpy(response->err_msg, "error: sha arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/git/commits/");
    strcat(url, sha);

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_git_ref_create(gh_client_t *client, const char *owner, const char *repo,
                              const char *data)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (data == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: data arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/git/refs");

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_git_ref_delete(gh_client_t *client, const char *owner, const char *repo,
                              const char *ref)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (ref == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: ref arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char *encoded_ref = gh_client_url_encode_path(ref);
    if (encoded_ref == NULL) {
        gh_client_set_error(response, "error: unable to encode ref");
        curl_slist_free_all(chunk);
        return response;
    }

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/git/refs/");
    strcat(url, encoded_ref);
    free(encoded_ref);

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "DELETE");

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_git_ref_get(gh_client_t *client, const char *owner, const char *repo,
                           const char *ref)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (ref == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: ref arg is NULL");
        return response;
    }

    char *encoded_ref = gh_client_url_encode_path(ref);
    if (encoded_ref == NULL) {
        gh_client_set_error(response, "error: unable to encode ref");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/git/ref/");
    strcat(url, encoded_ref);
    free(encoded_ref);

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_git_ref_matching_list(gh_client_t *client, const char *owner, const char *repo,
                                     const char *ref)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (ref == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: ref arg is NULL");
        return response;
    }

    char *encoded_ref = gh_client_url_encode_path(ref);
    if (encoded_ref == NULL) {
        gh_client_set_error(response, "error: unable to encode ref");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/git/matching-refs/");
    strcat(url, encoded_ref);
    free(encoded_ref);

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_git_ref_update(gh_client_t *client, const char *owner, const char *repo,
                              const char *ref, const char *data)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (ref == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: ref arg is NULL");
        return response;
    }

    if (data == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: data arg is NULL");
        return response;
    }

    char *encoded_ref = gh_client_url_encode_path(ref);
    if (encoded_ref == NULL) {
        gh_client_set_error(response, "error: unable to encode ref");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/git/refs/");
    strcat(url, encoded_ref);
    free(encoded_ref);

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "PATCH");
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_git_tag_create(gh_client_t *client, const char *owner, const char *repo,
                              const char *data)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (data == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: data arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/git/tags");

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_git_tag_get(gh_client_t *client, const char *owner, const char *repo,
                           const char *sha)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (sha == NULL) {
        response->err_msg = calloc(23, sizeof(char));
        strcpy(response->err_msg, "error: sha arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/git/tags/");
    strcat(url, sha);

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_branch_create_orphan(gh_client_t *client, const char *owner, const char *repo,
                                    const char *branch, const char *message,
                                    const char *tree_json)
{
    gh_client_response_t *response = NULL;
    gh_client_response_t *step = NULL;
    char tree_sha[65] = {0};
    char commit_sha[65] = {0};
    char *escaped_message = NULL;
    char *escaped_branch = NULL;
    char *tree_data = NULL;
    char *commit_data = NULL;
    char *ref_data = NULL;
    const char *tree_body = NULL;

    if (owner == NULL || repo == NULL || branch == NULL || message == NULL) {
        response = gh_client_response_new();
        gh_client_set_error(response, "error: owner, repo, branch or message arg is NULL");
        return response;
    }

    response = gh_client_response_new();

    tree_body = (tree_json == NULL || tree_json[0] == '\0') ? "[]" : tree_json;
    tree_data = calloc(strlen(tree_body)+16, sizeof(char));
    sprintf(tree_data, "{\"tree\":%s}", tree_body);

    step = gh_client_repo_git_tree_create(client, owner, repo, tree_data);
    free(tree_data);
    if (!gh_client_response_ok(step)) {
        gh_client_response_free(response);
        return step;
    }

    if (gh_client_extract_sha(step->resp, tree_sha, sizeof(tree_sha)) != 0) {
        gh_client_response_free(step);
        gh_client_set_error(response, "error: unable to parse tree sha");
        return response;
    }
    gh_client_response_free(step);

    escaped_message = gh_client_json_escape(message);
    commit_data = calloc(strlen(escaped_message)+strlen(tree_sha)+64, sizeof(char));
    sprintf(commit_data, "{\"message\":\"%s\",\"tree\":\"%s\",\"parents\":[]}",
            escaped_message, tree_sha);
    free(escaped_message);

    step = gh_client_repo_git_commit_create(client, owner, repo, commit_data);
    free(commit_data);
    if (!gh_client_response_ok(step)) {
        gh_client_response_free(response);
        return step;
    }

    if (gh_client_extract_sha(step->resp, commit_sha, sizeof(commit_sha)) != 0) {
        gh_client_response_free(step);
        gh_client_set_error(response, "error: unable to parse commit sha");
        return response;
    }
    gh_client_response_free(step);

    escaped_branch = gh_client_json_escape(branch);
    ref_data = calloc(strlen(escaped_branch)+strlen(commit_sha)+64, sizeof(char));
    sprintf(ref_data, "{\"ref\":\"refs/heads/%s\",\"sha\":\"%s\"}",
            escaped_branch, commit_sha);
    free(escaped_branch);

    gh_client_response_free(response);
    response = gh_client_repo_git_ref_create(client, owner, repo, ref_data);
    free(ref_data);

    return response;
}

gh_client_response_t*
gh_client_repo_branch_create(gh_client_t *client, const char *owner, const char *repo,
                             const char *branch, const char *sha)
{
    gh_client_response_t *response = NULL;
    char *escaped_branch = NULL;
    char *ref_data = NULL;

    if (owner == NULL || repo == NULL || branch == NULL || sha == NULL) {
        response = gh_client_response_new();
        gh_client_set_error(response, "error: owner, repo, branch or sha arg is NULL");
        return response;
    }

    escaped_branch = gh_client_json_escape(branch);
    ref_data = calloc(strlen(escaped_branch)+strlen(sha)+64, sizeof(char));
    sprintf(ref_data, "{\"ref\":\"refs/heads/%s\",\"sha\":\"%s\"}",
            escaped_branch, sha);
    free(escaped_branch);

    response = gh_client_repo_git_ref_create(client, owner, repo, ref_data);
    free(ref_data);

    return response;
}

gh_client_response_t*
gh_client_repo_branch_delete(gh_client_t *client, const char *owner, const char *repo,
                             const char *branch)
{
    gh_client_response_t *response = NULL;
    char *ref = NULL;

    if (owner == NULL || repo == NULL || branch == NULL) {
        response = gh_client_response_new();
        gh_client_set_error(response, "error: owner, repo or branch arg is NULL");
        return response;
    }

    ref = calloc(strlen(branch)+7, sizeof(char));
    strcpy(ref, "heads/");
    strcat(ref, branch);

    response = gh_client_repo_git_ref_delete(client, owner, repo, ref);
    free(ref);

    return response;
}

gh_client_response_t*
gh_client_repo_pull_request_list(gh_client_t *client, const char *owner, const char *repo,
                                 const gh_client_pull_req_opts_t *opts)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = {0};

    if (opts != NULL) {
        if (opts->page_url[0] != '\0') {
            strcpy(url, opts->page_url);
        } else {
            strcpy(url, GH_API_REPO_URL);
            strcat(url, owner);
            strcat(url, "/");
            strcat(url, repo);
            strcat(url, "/pulls");

            uint8_t first_param_set = 0;

            // The list pull requests API only accepts open/closed/all.
            // Merged pull requests are closed, so map MERGED to closed.
            if (opts->state == GH_ITEM_STATE_CLOSED ||
                opts->state == GH_ITEM_STATE_MERGED) {
                strcat(url, "?state=closed");
                first_param_set = 1;
            } else if (opts->state == GH_ITEM_STATE_ALL) {
                strcat(url, "?state=all");
                first_param_set = 1;
            }

            // set the list order. api def is desc
            if (opts->order == GH_ORDER_ASC) {
                strcat(url, first_param_set ? "&direction=asc" : "?direction=asc");
                first_param_set = 1;
            }

            if (opts->per_page > 30) {
                char pp_val[11] = {0};
                sprintf(pp_val, "%d", opts->per_page);
                strcat(url, first_param_set ? "&per_page=" : "?per_page=");
                strcat(url, pp_val);
                first_param_set = 1;
            }
        }
    } else {
        strcpy(url, GH_API_REPO_URL);
        strcat(url, owner);
        strcat(url, "/");
        strcat(url, repo);
        strcat(url, "/pulls");
    }

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_pull_request_get(gh_client_t *client, const char *owner, const char *repo,
                                const int unsigned id,
                                const gh_client_pull_req_opts_t *opts)
{
    CURL *curl = client->curl;
    (void)opts;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/pulls/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", id);
    strcat(url, id_val);

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_pull_request_create(gh_client_t *client, const char *owner, const char *repo,
                                   const char *data)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (data == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: data arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/pulls");

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_pull_request_update(gh_client_t *client, const char *owner, const char *repo,
                                   const unsigned int id, const char *data)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (data == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: data arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/pulls/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", id);
    strcat(url, id_val);

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "PATCH");
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_pull_request_files_list(gh_client_t *client, const char *owner, const char *repo,
                                       const unsigned int id,
                                       const gh_client_req_list_opts_t *opts)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = {0};

    if (opts != NULL && opts->page_url != NULL) {
        strcpy(url, opts->page_url);
    } else {
        strcpy(url, GH_API_REPO_URL);
        strcat(url, owner);
        strcat(url, "/");
        strcat(url, repo);
        strcat(url, "/pulls/");

        char id_val[11] = {0};
        sprintf(id_val, "%d", id);
        strcat(url, id_val);
        strcat(url, "/files");
    }

    if (opts != NULL && opts->page_url == NULL && opts->per_page > 30) {
        strcat(url, "?per_page=");

        char pp_val[11] = {0};
        sprintf(pp_val, "%d", opts->per_page);
        strcat(url, pp_val);
    }

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_pull_request_merged_get(gh_client_t *client, const char *owner, const char *repo,
                                       const unsigned int id)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/pulls/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", id);
    strcat(url, id_val);
    strcat(url, "/merge");

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_repo_pull_request_merge(gh_client_t *client, const char *owner, const char *repo,
                                  const unsigned int id, const char *data)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/pulls/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", id);
    strcat(url, id_val);
    strcat(url, "/merge");

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "PUT");
    if (data != NULL) {
        curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);
    }

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_user_logged_in_get(gh_client_t *client)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();
    struct curl_slist *chunk = NULL;

    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = {0};
    strcpy(url, GH_API_USER_URL);

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_user_by_id_get(gh_client_t *client, const char *username)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (username == NULL) {
        response->err_msg = calloc(28, sizeof(char));
        strcpy(response->err_msg, "error: username arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_USERS_URL;
    strcat(url, username);

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_user_by_id_hovercard_get(gh_client_t *client, const char *username)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (username == NULL) {
        response->err_msg = calloc(28, sizeof(char));
        strcpy(response->err_msg, "error: username arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_USERS_URL;
    strcat(url, username);
    strcat(url, "/hovercard");

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_user_blocked_list(gh_client_t *client, const gh_client_req_list_opts_t *opts)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = {0};
    
    if (opts != NULL && opts->page_url != NULL) {
        strcpy(url, opts->page_url);
    } else {
        strcpy(url, GH_API_USER_URL "/blocks");
    }

    if (opts != NULL && opts->page_url == NULL && opts->per_page > 30) {
        strcat(url, "?per_page=");

        char pp_val[11] = {0};
        sprintf(pp_val, "%d", opts->per_page);
        strcat(url, pp_val);
    }

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_user_blocked_by_id(gh_client_t *client, const char *username)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (username == NULL) {
        response->err_msg = calloc(28, sizeof(char));
        strcpy(response->err_msg, "error: username arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_USER_URL "/blocks/";
    strcat(url, username);

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_user_block_by_id(gh_client_t *client, const char *username)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (username == NULL) {
        response->err_msg = calloc(28, sizeof(char));
        strcpy(response->err_msg, "error: username arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_USER_URL "/blocks/";
    strcat(url, username);

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "PUT"); 

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_user_unblock_by_id(gh_client_t *client, const char *username)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (username == NULL) {
        response->err_msg = calloc(28, sizeof(char));
        strcpy(response->err_msg, "error: username arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_USER_URL "/blocks/";
    strcat(url, username);

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "DELETE"); 

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_user_followers_list(gh_client_t *client, const gh_client_req_list_opts_t *opts)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = {0};

    if (opts != NULL && opts->page_url != NULL) {
        strcpy(url, opts->page_url);
    } else {
        strcpy(url, GH_API_USER_URL "/followers");
    }

    if (opts != NULL && opts->page_url == NULL && opts->per_page > 30) {
        strcat(url, "?per_page=");

        char pp_val[11] = {0};
        sprintf(pp_val, "%d", opts->per_page);
        strcat(url, pp_val);
    }

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_user_rate_limit_info(gh_client_t *client)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_BASE_URL "/rate_limit";

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_user_stars_list(gh_client_t *client, const char *user,
                          const gh_client_req_list_opts_t *opts)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();
    
    if (user == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = {0};

    if (opts != NULL && opts->per_page > 30) {
        strcpy(url, GH_API_USERS_URL);
        strcat(url, user);
        strcat(url, "/starred");

        char pp_val[11] = {0};
        sprintf(pp_val, "%d", opts->per_page);
        strcat(url, "?per_page=");
        strcat(url, pp_val);
    } else if (opts != NULL && opts->page_url != NULL) {
        strcpy(url, opts->page_url);
    } else {
        strcpy(url, GH_API_USERS_URL);
        strcat(url, user);
        strcat(url, "/starred");
    }

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    
    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_user_repositories_list(gh_client_t *client, const char *user,
                                 const gh_client_req_list_opts_t *opts)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();
    
    if (user == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = {0};

    if (opts != NULL && opts->per_page > 30) {
        strcpy(url, GH_API_USERS_URL);
        strcat(url, user);
        strcat(url, "/repos");

        char pp_val[11] = {0};
        sprintf(pp_val, "%d", opts->per_page);
        strcat(url, "?per_page=");
        strcat(url, pp_val);
    } else if (opts != NULL && opts->page_url != NULL) {
        strcpy(url, opts->page_url);
    } else {
        strcpy(url, GH_API_USERS_URL);
        strcat(url, user);
        strcat(url, "/repos");
    }

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    
    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_issues_for_user_list(gh_client_t *client, const gh_client_issues_req_opts_t *opts)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = {0};
    if (opts != NULL && opts->page_url != NULL) {
        strcpy(url, opts->page_url);
    } else {
        strcpy(url, GH_API_ISSUES_URL);
    }

    if (opts != NULL && opts->page_url == NULL) {
        int first_param_set = 0;

        if (opts->labels != NULL) {
            strcat(url, first_param_set ? "&labels=" : "?labels=");
            strcat(url, opts->labels);
            first_param_set = 1;
        }
        if (opts->since != NULL) {
            strcat(url, first_param_set ? "&since=" : "?since=");
            strcat(url, opts->since);
            first_param_set = 1;
        }
        if (opts->per_page > 30) {
            char pp_val[11] = {0};
            sprintf(pp_val, "%d", opts->per_page);
            strcat(url, first_param_set ? "&per_page=" : "?per_page=");
            strcat(url, pp_val);
            first_param_set = 1;
        }
        if (opts->state == GH_ITEM_STATE_CLOSED) {
            strcat(url, first_param_set ? "&state=closed" : "?state=closed");
            first_param_set = 1;
        } else if (opts->state == GH_ITEM_STATE_ALL) {
            strcat(url, first_param_set ? "&state=all" : "?state=all");
            first_param_set = 1;
        }

        if (opts->filter == GH_ISSUE_FILTER_ALL) {
            strcat(url, first_param_set ? "&filter=all" : "?filter=all");
            first_param_set = 1;
        } else if (opts->filter == GH_ISSUE_FILTER_CREATED) {
            strcat(url, first_param_set ? "&filter=created" : "?filter=created");
            first_param_set = 1;
        } else if (opts->filter == GH_ISSUE_FILTER_MENTIONED) {
            strcat(url, first_param_set ? "&filter=mentioned" : "?filter=mentioned");
            first_param_set = 1;
        } else if (opts->filter == GH_ISSUE_FILTER_SUBSCRIBED) {
            strcat(url, first_param_set ? "&filter=subscribed" : "?filter=subscribed");
            first_param_set = 1;
        } else if (opts->filter == GH_ISSUE_FILTER_REPOS) {
            strcat(url, first_param_set ? "&filter=repos" : "?filter=repos");
            first_param_set = 1;
        }

        if (opts->sort == GH_ISSUE_SORT_UPDATED) {
            strcat(url, first_param_set ? "&sort=updated" : "?sort=updated");
            first_param_set = 1;
        } else if (opts->sort == GH_ISSUE_SORT_COMMENTS) {
            strcat(url, first_param_set ? "&sort=comments" : "?sort=comments");
            first_param_set = 1;
        }

        if (opts->order == GH_ORDER_ASC) {
            strcat(url, first_param_set ? "&direction=asc" : "?direction=asc");
            first_param_set = 1;
        }
    }

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_issues_by_repo_list(gh_client_t *client, const char *owner, const char *repo,
                            const gh_client_issues_req_opts_t *opts)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = {0};
    if (opts != NULL && opts->page_url != NULL) {
        strcpy(url, opts->page_url);
    } else {
        strcpy(url, GH_API_REPO_URL);
        strcat(url, owner);
        strcat(url, "/");
        strcat(url, repo);
        strcat(url, "/issues");
    }

    if (opts != NULL && opts->page_url == NULL) {
        int first_param_set = 0;

        if (opts->assignee != NULL) {
            strcat(url, first_param_set ? "&assignee=" : "?assignee=");
            strcat(url, opts->assignee);
            first_param_set = 1;
        }
        if (opts->creator != NULL) {
            strcat(url, first_param_set ? "&creator=" : "?creator=");
            strcat(url, opts->creator);
            first_param_set = 1;
        }
        if (opts->mention != NULL) {
            strcat(url, first_param_set ? "&mentioned=" : "?mentioned=");
            strcat(url, opts->mention);
            first_param_set = 1;
        }
        if (opts->labels != NULL) {
            strcat(url, first_param_set ? "&labels=" : "?labels=");
            strcat(url, opts->labels);
            first_param_set = 1;
        }
        if (opts->since != NULL) {
            strcat(url, first_param_set ? "&since=" : "?since=");
            strcat(url, opts->since);
            first_param_set = 1;
        }
        if (opts->per_page > 30) {
            char pp_val[11] = {0};
            sprintf(pp_val, "%d", opts->per_page);
            strcat(url, first_param_set ? "&per_page=" : "?per_page=");
            strcat(url, pp_val);
            first_param_set = 1;
        }
        if (opts->state == GH_ITEM_STATE_CLOSED) {
            strcat(url, first_param_set ? "&state=closed" : "?state=closed");
            first_param_set = 1;
        } else if (opts->state == GH_ITEM_STATE_ALL) {
            strcat(url, first_param_set ? "&state=all" : "?state=all");
            first_param_set = 1;
        }

        if (opts->sort == GH_ISSUE_SORT_UPDATED) {
            strcat(url, first_param_set ? "&sort=updated" : "?sort=updated");
            first_param_set = 1;
        } else if (opts->sort == GH_ISSUE_SORT_COMMENTS) {
            strcat(url, first_param_set ? "&sort=comments" : "?sort=comments");
            first_param_set = 1;
        }

        if (opts->order == GH_ORDER_ASC) {
            strcat(url, first_param_set ? "&direction=asc" : "?direction=asc");
            first_param_set = 1;
        }
    }

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_issue_create(gh_client_t *client, const char *owner, const char *repo, const char *data)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (data == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: data arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/issues");

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);

    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_issue_get(gh_client_t *client, const char *owner, const char *repo,
                    const int unsigned id)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/issues/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", id);
    strcat(url, id_val);

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_issue_update(gh_client_t *client, const char *owner, const char *repo,
                    const int unsigned id, const char *data)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (data == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: data arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/issues/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", id);
    strcat(url, id_val);

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "PATCH");
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);

    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_issue_lock(gh_client_t *client, const char *owner, const char *repo,
                     const int unsigned id, const char *data)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (data == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: data arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/issues/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", id);
    strcat(url, id_val);
    strcat(url, "/lock");

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "PUT");
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);

    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_issue_unlock(gh_client_t *client, const char *owner, const char *repo,
                    const int unsigned id)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/issues/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", id);
    strcat(url, id_val);
    strcat(url, "/lock");

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "DELETE");

    CURLcode res = curl_easy_perform(curl);

    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_events_by_org_list(gh_client_t *client, const char *owner,
                             const gh_client_issues_req_opts_t *opts)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();
    
    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = {0};

    if (opts != NULL && opts->per_page > 30) {
        strcpy(url, GH_API_ORGS_URL);
        strcat(url, "/");
        strcat(url, owner);
        strcat(url, "/events");
        strcat(url, "?per_page=");

        char pp_val[11] = {0};
        sprintf(pp_val, "%d", opts->per_page);
        strcat(url, pp_val);
    } else if (opts != NULL && opts->page_url != NULL) {
        strcpy(url, opts->page_url);
    } else {
        strcpy(url, GH_API_ORGS_URL);
        strcat(url, "/");
        strcat(url, owner);
        strcat(url, "/events");
    }

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    
    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_events_by_user_list(gh_client_t *client, const char *user,
                              const gh_client_issues_req_opts_t *opts)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();
    
    if (user == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: user arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = {0};

    if (opts != NULL && opts->per_page > 30) {
        strcpy(url, GH_API_USERS_URL);
        strcat(url, user);
        strcat(url, "/events/public");
        strcat(url, "?per_page=");

        char pp_val[11] = {0};
        sprintf(pp_val, "%d", opts->per_page);
        strcat(url, pp_val);
    } else if (opts != NULL && opts->page_url != NULL) {
        strcpy(url, opts->page_url);
    } else {
        strcpy(url, GH_API_USERS_URL);
        strcat(url, user);
        strcat(url, "/events/public");
    }

    gh_set_basic_curl_config(client, curl, chunk, url, response);
    
    CURLcode res = curl_easy_perform(curl);
    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_actions_billing_by_org(gh_client_t *client, const char *org)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (org == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: org arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_ORGS_URL "/";
    strcat(url, org);
    strcat(url, "/settings/billing/actions");

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);

    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_metrics_community_profile(gh_client_t *client, const char *owner, const char *repo)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();
    
    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/community/profile");

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);

    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_metrics_repository_clones(gh_client_t *client, const char *owner, const char *repo,
                                    const char *interval)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (interval == NULL) {
        response->err_msg = calloc(28, sizeof(char));
        strcpy(response->err_msg, "error: interval arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/traffic/clones");

    if (strcmp(interval, "day") != 0) {
        if (strcmp(interval, "week") != 0) {
            response->err_msg = calloc(17, sizeof(char));
            strcpy(response->err_msg, "invalid interval");
            curl_slist_free_all(chunk);
            return response;
        }

        strcat(url, "?per=");
        strcat(url, interval);
    }

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);

    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_metrics_top_referral_paths(gh_client_t *client, const char *owner, const char *repo)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/traffic/popular/paths");

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);

    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_metrics_top_referral_sources(gh_client_t *client, const char *owner, const char *repo)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/traffic/popular/referrers");

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);

    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_metrics_page_views(gh_client_t *client, const char *owner, const char *repo,
                             const char *interval)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    if (repo == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: repo arg is NULL");
        return response;
    }

    if (interval == NULL) {
        response->err_msg = calloc(28, sizeof(char));
        strcpy(response->err_msg, "error: interval arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/traffic/views");

    if (strcmp(interval, "day") != 0) {
        if (strcmp(interval, "week") != 0) {
            response->err_msg = calloc(17, sizeof(char));
            strcpy(response->err_msg, "invalid interval");
            curl_slist_free_all(chunk);
            return response;
        }

        strcat(url, "?per=");
        strcat(url, interval);
    }

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);

    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_codes_of_conduct_list(gh_client_t *client)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();
    struct curl_slist *chunk = NULL;

    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_BASE_URL "/codes_of_conduct";

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);

    return gh_client_finish(curl, response, res, chunk);
}

gh_client_response_t*
gh_client_code_of_conduct_get_by_key(gh_client_t *client, const char *key)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (key == NULL) {
        response->err_msg = calloc(23, sizeof(char));
        strcpy(response->err_msg, "error: key arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);

    char url[DEFAULT_URL_SIZE] = GH_API_BASE_URL "/codes_of_conduct/";
    strcat(url, key);

    gh_set_basic_curl_config(client, curl, chunk, url, response);

    CURLcode res = curl_easy_perform(curl);

    return gh_client_finish(curl, response, res, chunk);
}
