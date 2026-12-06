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

#define _DEFAULT_SOURCE
#include <ctype.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <curl/curl.h>

#include "github.h"

static const char GH_REQ_JSON_HEADER[] = "Accept: application/vnd.github+json";
static const char GH_REQ_VER_HEADER[] = "X-GitHub-Api-Version: 2026-03-10";
static const char GH_REQ_STAR_HEADER[] = "Accept: application/vnd.github.star+json";

#define DEFAULT_URL_SIZE 2048

struct gh_client {
    CURL *curl;
    char *token_header;
    char *user_agent;
    int verbose;
    long timeout;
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

    if (response == NULL || response->rate_limit_data == NULL) {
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
 * Apply the per-client settings and the common request wiring to a handle.
 */
static void
gh_set_basic_curl_config(gh_client_t *client, CURL *handle,
                         struct curl_slist *headers, const char *url,
                         gh_client_response_t *response)
{
    curl_easy_reset(handle);
    curl_easy_setopt(handle, CURLOPT_NOSIGNAL, 1L);
    curl_easy_setopt(handle, CURLOPT_VERBOSE, client->verbose ? 1L : 0L);
    curl_easy_setopt(handle, CURLOPT_TIMEOUT, client->timeout);
    curl_easy_setopt(handle, CURLOPT_URL, url);
    curl_easy_setopt(handle, CURLOPT_FOLLOWLOCATION, 1L);
    curl_easy_setopt(handle, CURLOPT_HTTPHEADER, headers);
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
gh_client_repo_release_asset_upload(gh_client_t *client, const char *upload_url, const char *name,
                                 const char *label, const char *file_path)
{
    CURL *curl = client->curl;
    gh_client_response_t *response = gh_client_response_new();

    if (upload_url == NULL) {
        response->err_msg = calloc(30, sizeof(char));
        strcpy(response->err_msg, "error: upload_url arg is NULL");
        return response;
    }

    if (file_path == NULL) {
        response->err_msg = calloc(29, sizeof(char));
        strcpy(response->err_msg, "error: file_path arg is NULL");
        return response;
    }
    
    FILE *fp = fopen(file_path, "rb");
    if (fp == NULL) {
        response->err_msg = calloc(20, sizeof(char));
        strcpy(response->err_msg, "error: cannot read file");
        return response;
    }
    
    if (fseek(fp, 0, SEEK_END) != 0) {
        fclose(fp);
        gh_client_set_error(response, "error: cannot read file");
        return response;
    }

    long file_size = ftell(fp);
    if (file_size < 0 || fseek(fp, 0, SEEK_SET) != 0) {
        fclose(fp);
        gh_client_set_error(response, "error: cannot read file");
        return response;
    }

    char *file_data = malloc(file_size > 0 ? (size_t)file_size : 1);
    if (file_data == NULL) {
        fclose(fp);
        gh_client_set_error(response, "error: cannot allocate file buffer");
        return response;
    }

    if (file_size > 0 &&
        fread(file_data, 1, (size_t)file_size, fp) != (size_t)file_size) {
        fclose(fp);
        free(file_data);
        gh_client_set_error(response, "error: cannot read file");
        return response;
    }
    fclose(fp);

    char url[DEFAULT_URL_SIZE] = {0};
    char *encoded_name = NULL;
    char *encoded_label = NULL;
    int written = 0;

    if (name != NULL) {
        encoded_name = gh_client_url_encode_path(name);
        if (encoded_name == NULL) {
            free(file_data);
            gh_client_set_error(response, "error: unable to encode asset name");
            return response;
        }
    }

    if (label != NULL && label[0] != '\0') {
        encoded_label = gh_client_url_encode_path(label);
        if (encoded_label == NULL) {
            free(encoded_name);
            free(file_data);
            gh_client_set_error(response, "error: unable to encode asset label");
            return response;
        }
    }

    written = snprintf(url, sizeof(url), "%s%sname=%s", upload_url,
                       strstr(upload_url, "?") == NULL ? "?" : "&",
                       encoded_name != NULL ? encoded_name : "");
    if (written < 0 || (size_t)written >= sizeof(url)) {
        free(encoded_name);
        free(encoded_label);
        free(file_data);
        gh_client_set_error(response, "error: upload url too long");
        return response;
    }

    if (encoded_label != NULL) {
        size_t used = (size_t)written;
        written = snprintf(url + used, sizeof(url) - used, "&label=%s", encoded_label);
        if (written < 0 || (size_t)written >= sizeof(url) - used) {
            free(encoded_name);
            free(encoded_label);
            free(file_data);
            gh_client_set_error(response, "error: upload url too long");
            return response;
        }
    }

    free(encoded_name);
    free(encoded_label);

    curl_easy_reset(curl);
    curl_easy_setopt(curl, CURLOPT_NOSIGNAL, 1L);
    curl_easy_setopt(curl, CURLOPT_VERBOSE, client->verbose ? 1L : 0L);
    curl_easy_setopt(curl, CURLOPT_TIMEOUT, client->timeout);

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, client->token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, client->user_agent);
    chunk = curl_slist_append(chunk, "Content-Type: application/octet-stream");

    curl_easy_setopt(curl, CURLOPT_URL, url);
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDSIZE, file_size);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, file_data);

    char content_length[50];
    snprintf(content_length, sizeof(content_length), "Content-Length: %ld", file_size);
    chunk = curl_slist_append(chunk, content_length);
    curl_easy_setopt(curl, CURLOPT_HTTPHEADER, chunk);
    curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 1L);
    curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, cb);
    curl_easy_setopt(curl, CURLOPT_WRITEDATA, (void*)response);
    
    CURLcode res = curl_easy_perform(curl);

    free(file_data);
    return gh_client_finish(curl, response, res, chunk);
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
    if (response == NULL) {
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
gh_client_url_encode_path(const char *input)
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
            c == '_' || c == '~' || c == '/') {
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
