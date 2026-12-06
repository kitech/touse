/*
 * Local unit tests for the non-network parts of libgithub.
 *
 * Build (no .o file in the repository):
 *   cc -I. -Wall -Wextra -o /tmp/gh_local_test tests/local_test.c -lcurl
 *   /tmp/gh_local_test
 */

#include "../github.c"

static int failures;

#define CHECK(cond) do {                                                   \
    if (!(cond)) {                                                         \
        fprintf(stderr, "%s:%d: CHECK failed: %s\n",                       \
                __FILE__, __LINE__, #cond);                                \
        failures++;                                                        \
    }                                                                      \
} while (0)

static void
test_url_is_api(void)
{
    CHECK(gh_url_is_api("https://api.github.com"));
    CHECK(gh_url_is_api("https://api.github.com/repos/o/r"));
    CHECK(!gh_url_is_api("http://api.github.com/repos/o/r"));
    CHECK(!gh_url_is_api("https://example.com/repos/o/r"));
    CHECK(!gh_url_is_api(NULL));
}

static void
test_retryable(void)
{
    CHECK(!gh_retryable(CURLE_OK, 200));
    CHECK(!gh_retryable(CURLE_OK, 404));
    CHECK(!gh_retryable(CURLE_OK, 422));
    CHECK(gh_retryable(CURLE_OK, 429));
    CHECK(gh_retryable(CURLE_OK, 500));
    CHECK(gh_retryable(CURLE_OK, 502));
    CHECK(gh_retryable(CURLE_OK, 503));
    CHECK(gh_retryable(CURLE_OK, 504));
    CHECK(!gh_retryable(CURLE_OK, 501));
    CHECK(gh_retryable(CURLE_OPERATION_TIMEDOUT, 0));
    CHECK(gh_retryable(CURLE_RECV_ERROR, 0));
    CHECK(!gh_retryable(CURLE_WRITE_ERROR, 0));
    CHECK(!gh_retryable(CURLE_ABORTED_BY_CALLBACK, 0));
}

static void
test_retry_defaults(void)
{
    int attempts = 0;
    int base = 0;
    int max = 0;

    gh_retry_defaults(NULL, &attempts, &base, &max);
    CHECK(attempts == GH_DEFAULT_ATTEMPTS);
    CHECK(base == GH_DEFAULT_RETRY_BASE_MS);
    CHECK(max == GH_DEFAULT_RETRY_MAX_MS);

    gh_client_retry_opts_t opts = {
        .max_attempts = 1,
        .base_delay_ms = 10,
        .max_delay_ms = 20,
    };
    gh_retry_defaults(&opts, &attempts, &base, &max);
    CHECK(attempts == 1);
    CHECK(base == 10);
    CHECK(max == 20);

    opts.max_attempts = 0;
    opts.base_delay_ms = 50;
    opts.max_delay_ms = 10;
    gh_retry_defaults(&opts, &attempts, &base, &max);
    CHECK(attempts == GH_DEFAULT_ATTEMPTS);
    CHECK(base == 50);
    CHECK(max == 50);
}

static void
test_retry_delay(void)
{
    gh_client_response_t res;
    memset(&res, 0, sizeof(res));

    CHECK(gh_retry_delay_ms(&res, 1, 500, 30000) == 500);
    CHECK(gh_retry_delay_ms(&res, 2, 500, 30000) == 1000);
    CHECK(gh_retry_delay_ms(&res, 3, 500, 30000) == 2000);
    CHECK(gh_retry_delay_ms(&res, 20, 500, 30000) == 30000);

    res.retry_after = 2;
    CHECK(gh_retry_delay_ms(&res, 5, 500, 30000) == 2000);

    res.retry_after = 120;
    CHECK(gh_retry_delay_ms(&res, 5, 500, 30000) == 30000);
}

static void
test_response(void)
{
    gh_client_response_t *res = gh_client_response_new();
    CHECK(res != NULL);
    if (res == NULL) {
        return;
    }

    res->resp = malloc(4);
    if (res->resp != NULL) {
        memcpy(res->resp, "abc", 4);
    }
    res->err_msg = malloc(4);
    if (res->err_msg != NULL) {
        memcpy(res->err_msg, "err", 4);
    }
    res->size = 3;
    res->resp_code = 200;
    strcpy(res->first_link, "first");
    res->resume_from = 7;
    res->bytes_written = 3;
    res->aborted_by_user = 1;
    res->retry_after = 9;
    if (res->rate_limit_data != NULL) {
        res->rate_limit_data->resource = malloc(5);
        if (res->rate_limit_data->resource != NULL) {
            memcpy(res->rate_limit_data->resource, "core", 5);
        }
    }

    gh_client_response_reset(res);
    CHECK(res->resp == NULL);
    CHECK(res->err_msg == NULL);
    CHECK(res->size == 0);
    CHECK(res->resp_code == 0);
    CHECK(res->first_link[0] == '\0');
    CHECK(res->resume_from == 0);
    CHECK(res->bytes_written == 0);
    CHECK(res->aborted_by_user == 0);
    CHECK(res->retry_after == 0);
    if (res->rate_limit_data != NULL) {
        CHECK(res->rate_limit_data->resource == NULL);
    }

    res->resp_code = 200;
    CHECK(gh_client_response_ok(res));
    res->err_msg = malloc(4);
    if (res->err_msg != NULL) {
        memcpy(res->err_msg, "err", 4);
    }
    CHECK(!gh_client_response_ok(res));

    res->resp_code = 500;
    CHECK(!gh_client_response_ok(res));

    gh_client_response_free(res);
}

static void
ref_b64(const unsigned char *in, size_t len, char *out)
{
    static const char table[] =
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    size_t i = 0;
    size_t j = 0;

    while (i + 3 <= len) {
        out[j++] = table[in[i] >> 2];
        out[j++] = table[((in[i] & 0x03) << 4) | (in[i + 1] >> 4)];
        out[j++] = table[((in[i + 1] & 0x0F) << 2) | (in[i + 2] >> 6)];
        out[j++] = table[in[i + 2] & 0x3F];
        i += 3;
    }

    if (i < len) {
        out[j++] = table[in[i] >> 2];
        if (i + 1 < len) {
            out[j++] = table[((in[i] & 0x03) << 4) | (in[i + 1] >> 4)];
            out[j++] = table[(in[i + 1] & 0x0F) << 2];
        } else {
            out[j++] = table[(in[i] & 0x03) << 4];
            out[j++] = '=';
        }
        out[j++] = '=';
    }

    out[j] = '\0';
}

static size_t
b64_drain(FILE *fp, size_t chunk, char *out, size_t cap)
{
    gh_b64_upload_t state;
    memset(&state, 0, sizeof(state));
    state.fp = fp;

    size_t total = 0;
    char buf[8192];

    for (;;) {
        size_t n = gh_b64_read_cb(buf, 1, chunk, &state);
        if (n == 0) {
            break;
        }
        if (total + n > cap) {
            return 0;
        }
        memcpy(out + total, buf, n);
        total += n;
    }

    return total;
}

static void
test_base64_stream(void)
{
    static const size_t sizes[] = {
        0, 1, 2, 3, 4, 5, 11, 100, 3071, 3072, 3073, 10000
    };
    static const size_t chunks[] = { 1, 2, 3, 4, 5, 7, 16, 64, 4096 };
    unsigned char data[10000];

    for (size_t i = 0; i < sizeof(data); i++) {
        data[i] = (unsigned char)(i * 31 + 7);
    }

    for (size_t si = 0; si < sizeof(sizes) / sizeof(sizes[0]); si++) {
        size_t len = sizes[si];
        FILE *fp = tmpfile();
        CHECK(fp != NULL);
        if (fp == NULL) {
            continue;
        }
        if (len > 0) {
            CHECK(fwrite(data, 1, len, fp) == len);
        }

        char b64[14000];
        char expected[20000];
        ref_b64(data, len, b64);
        int written = snprintf(expected, sizeof(expected), "%s%s%s",
                               GH_B64_PREFIX, b64, GH_B64_SUFFIX);
        CHECK(written >= 0 && (size_t)written < sizeof(expected));

        for (size_t ci = 0; ci < sizeof(chunks) / sizeof(chunks[0]); ci++) {
            CHECK(fseeko(fp, 0, SEEK_SET) == 0);
            char out[20000];
            size_t n = b64_drain(fp, chunks[ci], out, sizeof(out));
            CHECK(n == (size_t)written);
            if (n == (size_t)written) {
                CHECK(memcmp(out, expected, n) == 0);
            }
        }

        fclose(fp);
    }
}

static void
test_base64_seek(void)
{
    FILE *fp = tmpfile();
    CHECK(fp != NULL);
    if (fp == NULL) {
        return;
    }

    const char *text = "hello world";
    CHECK(fwrite(text, 1, strlen(text), fp) == strlen(text));
    CHECK(fseeko(fp, 0, SEEK_SET) == 0);

    gh_b64_upload_t state;
    memset(&state, 0, sizeof(state));
    state.fp = fp;

    char buf[64];
    CHECK(gh_b64_read_cb(buf, 1, 5, &state) == (size_t)5);
    CHECK(gh_b64_seek_cb(&state, 0, SEEK_SET) == CURL_SEEKFUNC_OK);
    CHECK(gh_b64_seek_cb(&state, 1, SEEK_SET) == CURL_SEEKFUNC_CANTSEEK);

    char out[256];
    size_t total = 0;
    for (;;) {
        size_t n = gh_b64_read_cb(out + total, 1, sizeof(out) - total, &state);
        if (n == 0) {
            break;
        }
        total += n;
        if (total >= sizeof(out)) {
            break;
        }
    }

    const char *expected =
        "{\"content\":\"aGVsbG8gd29ybGQ=\",\"encoding\":\"base64\"}";
    CHECK(total == strlen(expected));
    CHECK(total == strlen(expected) && memcmp(out, expected, total) == 0);

    fclose(fp);
}

typedef struct {
    char data[64];
    size_t len;
    int fail;
} capture_t;

static int
capture_write(void *userdata, const char *data, size_t len)
{
    capture_t *cap = (capture_t*)userdata;

    if (cap->fail) {
        return -1;
    }
    if (cap->len + len > sizeof(cap->data)) {
        return -1;
    }

    memcpy(cap->data + cap->len, data, len);
    cap->len += len;
    return 0;
}

static void
test_download_sink(void)
{
    capture_t cap;
    memset(&cap, 0, sizeof(cap));

    gh_download_state_t state;
    memset(&state, 0, sizeof(state));
    state.write = capture_write;
    state.write_userdata = &cap;
    state.accept_body = 1;

    char chunk[] = "abc";
    CHECK(gh_download_write_cb(chunk, 1, 3, &state) == (size_t)3);
    CHECK(cap.len == 3);
    CHECK(memcmp(cap.data, "abc", 3) == 0);
    CHECK(state.written == 3);

    state.accept_body = 0;
    CHECK(gh_download_write_cb(chunk, 1, 3, &state) == (size_t)3);
    CHECK(cap.len == 3);

    state.accept_body = 1;
    cap.fail = 1;
    CHECK(gh_download_write_cb(chunk, 1, 3, &state) == 0);
    CHECK(state.err == 1);
}

static void
test_download_resume_truncate(void)
{
    FILE *fp = tmpfile();
    CHECK(fp != NULL);
    if (fp == NULL) {
        return;
    }

    CHECK(fwrite("hello", 1, 5, fp) == (size_t)5);
    CHECK(fseeko(fp, 0, SEEK_END) == 0);

    gh_download_state_t state;
    memset(&state, 0, sizeof(state));
    state.fp = fp;
    state.write = gh_file_write;
    state.write_userdata = fp;
    state.allow_resume = 1;
    state.resume_from = 5;
    state.total_base = 5;
    state.last_status = 200;
    state.accept_body = 1;

    char chunk[] = "abc";
    CHECK(gh_download_write_cb(chunk, 1, 3, &state) == (size_t)3);
    CHECK(state.truncated == 1);
    CHECK(state.resume_from == 0);
    CHECK(state.total_base == 0);
    CHECK(state.written == 3);

    CHECK(fflush(fp) == 0);
    CHECK(fseeko(fp, 0, SEEK_SET) == 0);
    char buf[8] = { 0 };
    CHECK(fread(buf, 1, 3, fp) == (size_t)3);
    CHECK(memcmp(buf, "abc", 3) == 0);

    fclose(fp);
}

typedef struct {
    int calls;
    int ret;
    gh_client_progress_t last;
} progress_capture_t;

static int
capture_progress(const gh_client_progress_t *progress, void *userdata)
{
    progress_capture_t *cap = (progress_capture_t*)userdata;
    cap->calls++;
    cap->last = *progress;
    return cap->ret;
}

static void
test_progress_trampoline(void)
{
    progress_capture_t cap;
    memset(&cap, 0, sizeof(cap));

    gh_client_t client;
    memset(&client, 0, sizeof(client));
    client.progress_cb = capture_progress;
    client.progress_userdata = &cap;
    client.xfer_direction = GH_PROGRESS_DOWNLOAD;
    client.xfer_offset = 100;
    client.xfer_attempt = 2;
    client.xfer_max_attempts = 3;

    CHECK(gh_progress_trampoline(&client, 50, 10, 0, 0) == 0);
    CHECK(cap.calls == 1);
    CHECK(cap.last.direction == GH_PROGRESS_DOWNLOAD);
    CHECK(cap.last.offset == 100);
    CHECK(cap.last.total_known == 1);
    CHECK(cap.last.total == 150);
    CHECK(cap.last.current == 110);
    CHECK(cap.last.attempt == 2);
    CHECK(cap.last.max_attempts == 3);

    client.xfer_direction = GH_PROGRESS_UPLOAD;
    client.xfer_offset = 0;
    CHECK(gh_progress_trampoline(&client, 0, 0, 200, 50) == 0);
    CHECK(cap.last.direction == GH_PROGRESS_UPLOAD);
    CHECK(cap.last.total == 200);
    CHECK(cap.last.current == 50);

    client.xfer_direction = GH_PROGRESS_DOWNLOAD;
    CHECK(gh_progress_trampoline(&client, 0, 10, 0, 0) == 0);
    CHECK(cap.last.total_known == 0);
    CHECK(cap.last.total == 0);
    CHECK(cap.last.current == 10);

    cap.ret = 1;
    CHECK(gh_progress_trampoline(&client, 10, 1, 0, 0) == 1);
}

static void
test_download_validation(void)
{
    gh_client_response_t *res;
    gh_client_t dummy;
    gh_client_sink_t sink = {
        .userdata = NULL,
        .write = capture_write,
    };

    memset(&dummy, 0, sizeof(dummy));

    res = gh_client_download_to_sink(NULL, "https://api.github.com/x",
                                     NULL, NULL);
    CHECK(res != NULL);
    if (res != NULL) {
        CHECK(res->err_msg != NULL);
        gh_client_response_free(res);
    }

    res = gh_client_download_to_sink(&dummy, "https://example.com/x",
                                     &sink, NULL);
    CHECK(res != NULL);
    if (res != NULL) {
        CHECK(res->err_msg != NULL);
        gh_client_response_free(res);
    }

    res = gh_client_download_to_sink(&dummy, "https://api.github.com/x",
                                     NULL, NULL);
    CHECK(res != NULL);
    if (res != NULL) {
        CHECK(res->err_msg != NULL);
        gh_client_response_free(res);
    }
}

static void
test_url_encode(void)
{
    char *segment = gh_client_url_encode_segment("a/b c+d");
    CHECK(segment != NULL);
    if (segment != NULL) {
        CHECK(strcmp(segment, "a%2Fb%20c%2Bd") == 0);
        free(segment);
    }

    char *path = gh_client_url_encode_path("a/b c+d");
    CHECK(path != NULL);
    if (path != NULL) {
        CHECK(strcmp(path, "a/b%20c%2Bd") == 0);
        free(path);
    }
}

static void
test_download_public_validation(void)
{
    gh_client_t dummy;
    memset(&dummy, 0, sizeof(dummy));

    gh_client_download_opts_t opts = {
        .dest_path = "/tmp/gh-public-web-test",
        .resume = 0,
    };

    gh_client_response_t *res =
        gh_client_download_public(&dummy, "http://example.com/x", &opts);
    CHECK(res != NULL);
    if (res != NULL) {
        CHECK(res->err_msg != NULL);
        gh_client_response_free(res);
    }

    res = gh_client_download_public(NULL, "https://example.com/x", &opts);
    CHECK(res != NULL);
    if (res != NULL) {
        CHECK(res->err_msg != NULL);
        gh_client_response_free(res);
    }

    res = gh_client_repo_archive_download_web(&dummy, "o", "r", "",
        GH_ARCHIVE_REF_BRANCH, GH_ARCHIVE_ZIPBALL, &opts);
    CHECK(res != NULL);
    if (res != NULL) {
        CHECK(res->err_msg != NULL);
        gh_client_response_free(res);
    }

    res = gh_client_repo_contents_download_web(&dummy, "o", "r", "p", "",
        &opts);
    CHECK(res != NULL);
    if (res != NULL) {
        CHECK(res->err_msg != NULL);
        gh_client_response_free(res);
    }

    res = gh_client_repo_release_asset_download_web(&dummy, "o", "r", "v1",
        "", &opts);
    CHECK(res != NULL);
    if (res != NULL) {
        CHECK(res->err_msg != NULL);
        gh_client_response_free(res);
    }

    res = gh_client_repo_commit_diff_download_web(&dummy, "o", "r", "", &opts);
    CHECK(res != NULL);
    if (res != NULL) {
        CHECK(res->err_msg != NULL);
        gh_client_response_free(res);
    }
}

int
main(void)
{
    test_url_is_api();
    test_retryable();
    test_retry_defaults();
    test_retry_delay();
    test_response();
    test_base64_stream();
    test_base64_seek();
    test_download_sink();
    test_download_resume_truncate();
    test_progress_trampoline();
    test_download_validation();
    test_url_encode();
    test_download_public_validation();

    if (failures != 0) {
        fprintf(stderr, "%d local unit test check(s) failed\n", failures);
        return 1;
    }

    printf("local unit tests passed\n");
    return 0;
}
