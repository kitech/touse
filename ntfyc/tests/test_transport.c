#ifndef _WIN32
#define _POSIX_C_SOURCE 200809L
#endif

#include "ntfyc_internal.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void test_topics_path(void) {
    CURL *curl = curl_easy_init();
    char *p;
    assert(curl != NULL);

    p = ntfyc__build_topics_path(curl, "a,b");
    assert(p && strcmp(p, "a,b") == 0);
    free(p);

    p = ntfyc__build_topics_path(curl, " a , b ");
    assert(p && strcmp(p, "a,b") == 0);
    free(p);

    p = ntfyc__build_topics_path(curl, "a,,b,");
    assert(p && strcmp(p, "a,b") == 0);
    free(p);

    p = ntfyc__build_topics_path(curl, "a b");
    assert(p && strcmp(p, "a%20b") == 0);
    free(p);

    p = ntfyc__build_topics_path(curl, "a/b");
    assert(p && strcmp(p, "a%2Fb") == 0);
    free(p);

    p = ntfyc__build_topics_path(curl, " , ");
    assert(p == NULL);

    curl_easy_cleanup(curl);
}

static void test_base_topic_url(void) {
    CURL *curl = curl_easy_init();
    char *u;
    assert(curl != NULL);

    u = ntfyc__build_base_topic_url(curl, NULL, "a,b", "/json");
    assert(u && strcmp(u, "https://ntfy.sh/a,b/json") == 0);
    free(u);

    u = ntfyc__build_base_topic_url(curl, "http://localhost:8080/", "t", "");
    assert(u && strcmp(u, "http://localhost:8080/t") == 0);
    free(u);

    u = ntfyc__build_base_topic_url(curl, "http://localhost:8080", "t", "/json");
    assert(u && strcmp(u, "http://localhost:8080/t/json") == 0);
    free(u);

    u = ntfyc__build_base_topic_url(curl, "https://ntfy.sh", "", "");
    assert(u == NULL);

    curl_easy_cleanup(curl);
}

static void test_sub_url(void) {
    CURL *curl = curl_easy_init();
    ntfyc_sub_req req;
    char *u;
    assert(curl != NULL);

    memset(&req, 0, sizeof(req));
    req.topic = "a,b";
    req.since = "10m";
    req.poll = 1;
    req.sched = 1;
    req.message_filter = "hello world";
    req.priority_filter = "high,urgent";
    u = ntfyc__build_sub_url(curl, &req);
    assert(u != NULL);
    assert(strstr(u, "https://ntfy.sh/a,b/json?") == u);
    assert(strstr(u, "since=10m") != NULL);
    assert(strstr(u, "poll=1") != NULL);
    assert(strstr(u, "sched=1") != NULL);
    assert(strstr(u, "message=hello%20world") != NULL);
    assert(strstr(u, "priority=high%2Curgent") != NULL);
    free(u);

    memset(&req, 0, sizeof(req));
    u = ntfyc__build_sub_url(curl, &req);
    assert(u == NULL);

    curl_easy_cleanup(curl);
}

static void test_http_status(void) {
    assert(ntfyc__parse_http_status("HTTP/1.1 200 OK\r\n") == 200);
    assert(ntfyc__parse_http_status("HTTP/2 404\r\n") == 404);
    assert(ntfyc__parse_http_status("HTTP/1.1 100 Continue\r\n") == 100);
    assert(ntfyc__parse_http_status("HTTP/1.1 200") == 200);
    assert(ntfyc__parse_http_status("HTTP/1.1 20 OK\r\n") == 0);
    assert(ntfyc__parse_http_status("HTTP/1.1 abc\r\n") == 0);
    assert(ntfyc__parse_http_status("garbage") == 0);
    assert(ntfyc__parse_http_status(NULL) == 0);
}

#ifndef _WIN32
static void test_proxy_env(void) {
    unsetenv("https_proxy");
    unsetenv("HTTPS_PROXY");
    unsetenv("http_proxy");
    unsetenv("HTTP_PROXY");
    unsetenv("all_proxy");
    unsetenv("ALL_PROXY");

    assert(ntfyc__proxy_env_for_url("https://ntfy.sh") == NULL);
    setenv("HTTPS_PROXY", "http://upper:8080", 1);
    assert(strcmp(ntfyc__proxy_env_for_url("https://ntfy.sh"), "http://upper:8080") == 0);
    setenv("https_proxy", "http://lower:8080", 1);
    assert(strcmp(ntfyc__proxy_env_for_url("https://ntfy.sh"), "http://lower:8080") == 0);
    unsetenv("https_proxy");
    unsetenv("HTTPS_PROXY");
    setenv("ALL_PROXY", "socks5://all:1080", 1);
    assert(strcmp(ntfyc__proxy_env_for_url("https://ntfy.sh"), "socks5://all:1080") == 0);
    assert(strcmp(ntfyc__proxy_env_for_url("http://ntfy.sh"), "socks5://all:1080") == 0);
    unsetenv("ALL_PROXY");

    setenv("http_proxy", "http://plain:3128", 1);
    assert(strcmp(ntfyc__proxy_env_for_url("http://ntfy.sh"), "http://plain:3128") == 0);
    assert(ntfyc__proxy_env_for_url("https://ntfy.sh") == NULL);
    unsetenv("http_proxy");
}
#endif

int main(void) {
    test_topics_path();
    test_base_topic_url();
    test_sub_url();
    test_http_status();
#ifndef _WIN32
    test_proxy_env();
#endif
    puts("ok");
    return 0;
}
