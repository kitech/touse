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

#define GH_REQ_JSON_HEADER "Accept: application/vnd.github+json"
#define GH_REQ_VER_HEADER  "X-GitHub-Api-Version: 2026-03-10"
#define GH_REQ_STAR_HEADER "Accept: application/vnd.github.star+json"

// the GitHub API requires a user agent to be set so we 
// check if one is set and set one if not.
#define GH_REQ_DEF_UA_HEADER user_agent

#define TOKEN_HEADER_SIZE       256
#define DEFAULT_URL_SIZE        2048
#define DEFAULT_USER_AGENT_SIZE 255

#define SET_BASIC_CURL_CONFIG                                  \
    curl_easy_setopt(curl, CURLOPT_URL, &url);                 \
    curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 1L);        \
    curl_easy_setopt(curl, CURLOPT_HTTPHEADER, chunk);         \
    curl_easy_setopt(curl, CURLOPT_HEADERFUNCTION, header_cb); \
    curl_easy_setopt(curl, CURLOPT_HEADERDATA, response);      \
    curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, cb);         \
    curl_easy_setopt(curl, CURLOPT_WRITEDATA, (void*)response);

#define CURL_CALL_ERROR_CHECK                                        \
    if (res != CURLE_OK) {                                           \
        char *err_msg = (char *)curl_easy_strerror(res);             \
        response->err_msg = calloc(strlen(err_msg)+1, sizeof(char)); \
        strcpy(response->err_msg, err_msg);                          \
        curl_slist_free_all(chunk);                                  \
        return response;                                             \
    }

static CURL *curl = NULL;
static char token_header[TOKEN_HEADER_SIZE];
static char user_agent[DEFAULT_USER_AGENT_SIZE] = "User-Agent: bd-gh-c-lib";

int
gh_client_init(const char *token)
{
    if (token == NULL ||
        strlen(token) >= TOKEN_HEADER_SIZE - strlen("Authorization: Bearer ")) {
        return 1;
    }

    curl_global_init(CURL_GLOBAL_DEFAULT);
    curl = curl_easy_init();
    if (!curl) {
        return 1;
    }

    strcpy(token_header, "Authorization: Bearer ");
    strcat(token_header, token);

    return 0;
}

void
gh_client_set_user_agent(const char *ua)
{
    if (ua == NULL) {
        return;
    }

    memset(user_agent, 0, DEFAULT_USER_AGENT_SIZE);
    strcpy(user_agent, "User-Agent: ");
    strncat(user_agent, ua, DEFAULT_USER_AGENT_SIZE - strlen(user_agent) - 1);
}

void
gh_client_set_verbose(int verbose)
{
    if (curl == NULL) {
        return;
    }

    curl_easy_setopt(curl, CURLOPT_VERBOSE, verbose ? 1L : 0L);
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
        res->resp = calloc(res->size + realsize+1, sizeof(char));
    }else {
        char *ptr = realloc(res->resp, res->size + realsize+1);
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
    char *token = strtok((char *)header, ",");

    while (token != NULL && link_count < count) {
        char *url_start = strchr(token, '<');
        char *url_end = strchr(token, '>');
        char *rel_start = strstr(token, "rel=\"");
        char *rel_end = strchr(rel_start, '\"');

        if (url_start && url_end && rel_start && rel_end) {
            *url_end = '\0';
            *rel_end = '\0';

            strcpy(links[link_count].url, url_start + 1);
            strcpy(links[link_count].rel, rel_start + 5);

            link_count++;
        }

        token = strtok(NULL, ",");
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

    char *line = strtok(buffer, "\r\n");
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
            parse_link_header(value, links, link_count);
            

            for (int i = 0; i < link_count; i++) {
                if (strstr(links[i].rel, "first\"") != NULL) {
                    strcpy(response->first_link, links[i].url);
                }
                if (strstr(links[i].rel, "prev\"") != NULL) {
                    strcpy(response->prev_link, links[i].url);
                }
                if (strstr(links[i].rel, "next") != NULL) {
                    strcpy(response->next_link, links[i].url);
                }

                if (strstr(links[i].rel, "last\"") != NULL) {
                    strcpy(response->last_link, links[i].url);
                }
            }
        }
    }

    return total_size;
}

/**
 * Create and return a new pointer for response data.
 */
static inline gh_client_response_t*
gh_client_response_new()
{
    gh_client_response_t *resp = calloc(1, sizeof(gh_client_response_t));
    resp->rate_limit_data = calloc(1, sizeof(gh_client_rate_limit_data_t));

    return resp;
}

gh_client_response_t*
gh_client_octocat_says()
{
    gh_client_response_t *response = gh_client_response_new();
    struct curl_slist *chunk = NULL;
    
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[GH_MAX_URL_LEN] = GH_API_BASE_URL "/octocat";
    SET_BASIC_CURL_CONFIG;

    curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 1L);
    curl_easy_setopt(curl, CURLOPT_HTTPHEADER, chunk);
    curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, cb);
    curl_easy_setopt(curl, CURLOPT_WRITEDATA, (void*)response);

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);

    if (res != CURLE_OK) {
        char *err_msg = (char*)curl_easy_strerror(res);
        if (err_msg != NULL) {
            response->err_msg = calloc(strlen(err_msg)+1, sizeof(char));
            strcpy(response->err_msg, err_msg);
        } else {
            response->err_msg = calloc(strlen(response->resp)+1, sizeof(char));
            strcpy(response->err_msg, response->resp);
            free(response->resp);
            response->resp = NULL;
        }

        curl_slist_free_all(chunk);

        return response;
    }
    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_list_by_org_name(const char *owner,
                                const gh_client_req_list_opts_t *opts)
{
    gh_client_response_t *response = gh_client_response_new();
    
    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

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

    SET_BASIC_CURL_CONFIG;
    
    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);
    
    return response; 
}

gh_client_response_t*
gh_client_repo_get(const char *owner, const char *repo,
                           const gh_client_req_list_opts_t *opts)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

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

    SET_BASIC_CURL_CONFIG;
    
    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);
    
return response; 
}

gh_client_response_t*
gh_client_repo_release_asset_update(const char *owner, const char *repo,
                                  const unsigned int asset_id,
                                  const char *data)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/releases/assets/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", asset_id);
    strcat(url, id_val);

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "PATCH");
    curl_easy_setopt(curl, CURLOPT_POSTFIELDSIZE, strlen(data));
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response; 
}

gh_client_response_t*
gh_client_repo_release_asset_delete(const char *owner, const char *repo,
                                 const unsigned int asset_id)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/releases/assets/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", asset_id);
    strcat(url, id_val);

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "DELETE");

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response; 
}

gh_client_response_t*
gh_client_repo_release_asset_upload(const char *upload_url, const char *name,
                                 const char *label, const char *file_path)
{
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
    
    fseek(fp, 0, SEEK_END);
    long file_size = ftell(fp);
    fseek(fp, 0, SEEK_SET);
    
    char *file_data = malloc(file_size);
    fread(file_data, 1, file_size, fp);
    fclose(fp);
    
    char url[DEFAULT_URL_SIZE] = {0};
    strncpy(url, upload_url, DEFAULT_URL_SIZE - 1);
    
    if (strstr(url, "?") == NULL) {
        strcat(url, "?");
    } else {
        strcat(url, "&");
    }
    
    strcat(url, "name=");
    if (name) strcat(url, name);
    
    if (label && strlen(label) > 0) {
        strcat(url, "&label=");
        strcat(url, label);
    }
    
    CURL *curl = curl_easy_init();
    if (curl == NULL) {
        response->err_msg = calloc(30, sizeof(char));
        strcpy(response->err_msg, "error: curl_easy_init failed");
        free(file_data);
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);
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
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    if (res != CURLE_OK) {
        response->err_msg = calloc(50, sizeof(char));
        strcpy(response->err_msg, curl_easy_strerror(res));
    }

    free(file_data);
    curl_slist_free_all(chunk);
    curl_easy_cleanup(curl);

    return response; 
}

gh_client_response_t*
gh_client_repo_create(const char *owner, const char *data)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_ORGS_URL;
    strcat(url, "/");
    strcat(url, owner);
    strcat(url, "/repos");

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);

    CURL_CALL_ERROR_CHECK;
    curl_slist_free_all(chunk);

    return response;    
}

gh_client_response_t*
gh_client_repo_create_personal(const char *data)
{
    gh_client_response_t *response = gh_client_response_new();

    if (data == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: data arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_USER_URL "/repos";

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);

    CURL_CALL_ERROR_CHECK;
    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_create_from_template(const char *template_owner,
                                    const char *template_repo,
                                    const char *data)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, template_owner);
    strcat(url, "/");
    strcat(url, template_repo);
    strcat(url, "/generate");

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);

    CURL_CALL_ERROR_CHECK;
    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_update(const char *owner, const char *repo, const char *data)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "PATCH");
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);

    CURL_CALL_ERROR_CHECK;
    curl_slist_free_all(chunk);

    return response; 
}

gh_client_response_t*
gh_client_repo_languages_list(const char *owner, const char *repo,
                              const gh_client_req_list_opts_t *opts)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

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

    SET_BASIC_CURL_CONFIG;
    
    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);
    
    return response; 
}

gh_client_response_t*
gh_client_repo_delete(const char *owner, const char *repo)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "DELETE");

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);

    CURL_CALL_ERROR_CHECK;
    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_releases_list(const char *owner, const char *repo,
                            const gh_client_req_list_opts_t *opts)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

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

    SET_BASIC_CURL_CONFIG;
    
    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);
    
    return response;
}

gh_client_response_t*
gh_client_repo_releases_latest(const char *owner, const char *repo)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/releases/latest");

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_release_by_tag(const char *owner, const char *repo,
                              const char *tag)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/releases/tags/");
    strcat(url, tag);

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_release_by_id(const char *owner, const char *repo,
                             const unsigned int id)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/releases/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", id);
    strcat(url, id_val);

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_release_create(const char *owner, const char *repo,
                              const char *data)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/releases");

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);

    CURL_CALL_ERROR_CHECK;
    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_release_update(const char *owner, const char *repo,
                              const unsigned int id, const char *data)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/releases/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", id);
    strcat(url, id_val);

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "PATCH");
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);

    CURL_CALL_ERROR_CHECK;
    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_release_delete(const char *owner, const char *repo,
                              const unsigned int id)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/releases/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", id);
    strcat(url, id_val);

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "DELETE");

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);

    CURL_CALL_ERROR_CHECK;
    curl_slist_free_all(chunk);

    return response; 
}

gh_client_response_t*
gh_client_repo_release_gen_notes(const char *owner, const char *repo,
                                 const char *data)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/releases/generate-notes");

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_release_assets_list(const char *owner, const char *repo,
                                   const unsigned int id,
                                   const gh_client_req_list_opts_t *opts)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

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

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_release_asset_get(const char *owner, const char *repo,
                                 const unsigned int id)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/releases/assets/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", id);
    strcat(url, id_val);


    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response; 
}

gh_client_response_t*
gh_client_repo_stargasers_list(const char *owner, const char *repo,
                               const gh_client_commits_list_opts_t *opts)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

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

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_commits_list(const char *owner, const char *repo,
                            const gh_client_commits_list_opts_t *opts)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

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

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_pr_commits_list(const char *owner, const char *repo,
                               const char *sha,
                               const gh_client_req_list_opts_t *opts)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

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

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_commit_get(const char *owner, const char *repo,
                          const char *sha)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/commits");
    strcat(url, "/");
    strcat(url, sha);

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_commits_compare(const char *owner, const char *repo,
                               const char *base, const char *head)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/compare");
    strcat(url, "/");
    strcat(url, base);
    strcat(url, "...");
    strcat(url, head);

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;  
}

gh_client_response_t*
gh_client_repo_branches_list(const char *owner, const char *repo,
                             const gh_client_req_list_opts_t *opts)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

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

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_branch_get(const char *owner, const char *repo,
                          const char *branch)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/branches/");
    strcat(url, branch);

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_branch_rename(const char *owner, const char *repo,
                             const char *branch, const char *data)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/branches/");
    strcat(url, branch);
    strcat(url, "/rename");

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_branch_sync_upstream(const char *owner, const char *repo,
                                    const char *data)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/merge-upstream");

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_branch_merge(const char *owner, const char *repo,
                            const char *data)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/merges");

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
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

static int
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
gh_client_repo_git_blob_create(const char *owner, const char *repo,
                               const char *data)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/git/blobs");

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_git_blob_get(const char *owner, const char *repo,
                            const char *sha)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/git/blobs/");
    strcat(url, sha);

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_git_tree_create(const char *owner, const char *repo,
                               const char *data)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/git/trees");

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_git_tree_get(const char *owner, const char *repo,
                            const char *sha, bool recursive)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/git/trees/");
    strcat(url, sha);

    if (recursive) {
        strcat(url, "?recursive=1");
    }

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_git_commit_create(const char *owner, const char *repo,
                                 const char *data)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/git/commits");

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_git_commit_get(const char *owner, const char *repo,
                              const char *sha)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/git/commits/");
    strcat(url, sha);

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_git_ref_create(const char *owner, const char *repo,
                              const char *data)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/git/refs");

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_git_ref_delete(const char *owner, const char *repo,
                              const char *ref)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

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

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "DELETE");

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_git_ref_get(const char *owner, const char *repo,
                           const char *ref)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/git/ref/");
    strcat(url, encoded_ref);
    free(encoded_ref);

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_git_ref_matching_list(const char *owner, const char *repo,
                                     const char *ref)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/git/matching-refs/");
    strcat(url, encoded_ref);
    free(encoded_ref);

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_git_ref_update(const char *owner, const char *repo,
                              const char *ref, const char *data)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/git/refs/");
    strcat(url, encoded_ref);
    free(encoded_ref);

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "PATCH");
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_git_tag_create(const char *owner, const char *repo,
                              const char *data)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/git/tags");

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_git_tag_get(const char *owner, const char *repo,
                           const char *sha)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/git/tags/");
    strcat(url, sha);

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_branch_create_orphan(const char *owner, const char *repo,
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

    step = gh_client_repo_git_tree_create(owner, repo, tree_data);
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

    step = gh_client_repo_git_commit_create(owner, repo, commit_data);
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
    response = gh_client_repo_git_ref_create(owner, repo, ref_data);
    free(ref_data);

    return response;
}

gh_client_response_t*
gh_client_repo_branch_create(const char *owner, const char *repo,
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

    response = gh_client_repo_git_ref_create(owner, repo, ref_data);
    free(ref_data);

    return response;
}

gh_client_response_t*
gh_client_repo_branch_delete(const char *owner, const char *repo,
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

    response = gh_client_repo_git_ref_delete(owner, repo, ref);
    free(ref);

    return response;
}

gh_client_response_t*
gh_client_repo_pull_request_list(const char *owner, const char *repo,
                                 const gh_client_pull_req_opts_t *opts)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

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

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_pull_request_get(const char *owner, const char *repo,
                                const int unsigned id,
                                const gh_client_pull_req_opts_t *opts)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/pulls/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", id);
    strcat(url, id_val);

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_pull_request_create(const char *owner, const char *repo,
                                   const char *data)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/pulls");

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_pull_request_update(const char *owner, const char *repo,
                                   const unsigned int id, const char *data)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/pulls/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", id);
    strcat(url, id_val);

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "PATCH");
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_pull_request_files_list(const char *owner, const char *repo,
                                       const unsigned int id,
                                       const gh_client_req_list_opts_t *opts)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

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

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_pull_request_merged_get(const char *owner, const char *repo,
                                       const unsigned int id)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/pulls/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", id);
    strcat(url, id_val);
    strcat(url, "/merge");

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_repo_pull_request_merge(const char *owner, const char *repo,
                                  const unsigned int id, const char *data)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/pulls/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", id);
    strcat(url, id_val);
    strcat(url, "/merge");

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "PUT");
    if (data != NULL) {
        curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);
    }

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_user_logged_in_get()
{
    gh_client_response_t *response = gh_client_response_new();
    struct curl_slist *chunk = NULL;

    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = {0};
    strcpy(url, GH_API_USER_URL);

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_user_by_id_get(const char *username)
{
    gh_client_response_t *response = gh_client_response_new();

    if (username == NULL) {
        response->err_msg = calloc(28, sizeof(char));
        strcpy(response->err_msg, "error: username arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_USERS_URL;
    strcat(url, username);

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_user_by_id_hovercard_get(const char *username)
{
    gh_client_response_t *response = gh_client_response_new();

    if (username == NULL) {
        response->err_msg = calloc(28, sizeof(char));
        strcpy(response->err_msg, "error: username arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_USERS_URL;
    strcat(url, username);
    strcat(url, "/hovercard");

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_user_blocked_list(const gh_client_req_list_opts_t *opts)
{
    gh_client_response_t *response = gh_client_response_new();

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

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

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_user_blocked_by_id(const char *username)
{
    gh_client_response_t *response = gh_client_response_new();

    if (username == NULL) {
        response->err_msg = calloc(28, sizeof(char));
        strcpy(response->err_msg, "error: username arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_USER_URL "/blocks/";
    strcat(url, username);

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response; 
}

gh_client_response_t*
gh_client_user_block_by_id(const char *username)
{
    gh_client_response_t *response = gh_client_response_new();

    if (username == NULL) {
        response->err_msg = calloc(28, sizeof(char));
        strcpy(response->err_msg, "error: username arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_USER_URL "/blocks/";
    strcat(url, username);

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "PUT"); 

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response; 
}

gh_client_response_t*
gh_client_user_unblock_by_id(const char *username)
{
    gh_client_response_t *response = gh_client_response_new();

    if (username == NULL) {
        response->err_msg = calloc(28, sizeof(char));
        strcpy(response->err_msg, "error: username arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_USER_URL "/blocks/";
    strcat(url, username);

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "DELETE"); 

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_user_followers_list(const gh_client_req_list_opts_t *opts)
{
    gh_client_response_t *response = gh_client_response_new();

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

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

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_user_rate_limit_info()
{
    gh_client_response_t *response = gh_client_response_new();

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_BASE_URL "/rate_limit";

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_user_stars_list(const char *user,
                          const gh_client_req_list_opts_t *opts)
{
    gh_client_response_t *response = gh_client_response_new();
    
    if (user == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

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

    SET_BASIC_CURL_CONFIG;
    
    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);
    
    return response;    
}

gh_client_response_t*
gh_client_user_repositories_list(const char *user,
                                 const gh_client_req_list_opts_t *opts)
{
    gh_client_response_t *response = gh_client_response_new();
    
    if (user == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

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

    SET_BASIC_CURL_CONFIG;
    
    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);
    
    return response;    
}

gh_client_response_t*
gh_client_issues_for_user_list(const gh_client_issues_req_opts_t *opts)
{
    gh_client_response_t *response = gh_client_response_new();

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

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

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_issues_by_repo_list(const char *owner, const char *repo,
                            const gh_client_issues_req_opts_t *opts)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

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

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_issue_create(const char *owner, const char *repo, const char *data)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/issues");

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_POST, 1L);
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);

    CURL_CALL_ERROR_CHECK;
    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_issue_get(const char *owner, const char *repo,
                    const int unsigned id)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/issues/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", id);
    strcat(url, id_val);

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_issue_update(const char *owner, const char *repo,
                    const int unsigned id, const char *data)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/issues/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", id);
    strcat(url, id_val);

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "PATCH");
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);

    CURL_CALL_ERROR_CHECK;
    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_issue_lock(const char *owner, const char *repo,
                     const int unsigned id, const char *data)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/issues/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", id);
    strcat(url, id_val);
    strcat(url, "/lock");

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "PUT");
    curl_easy_setopt(curl, CURLOPT_POSTFIELDS, data);

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);

    CURL_CALL_ERROR_CHECK;
    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_issue_unlock(const char *owner, const char *repo,
                    const int unsigned id)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/issues/");

    char id_val[11] = {0};
    sprintf(id_val, "%d", id);
    strcat(url, id_val);
    strcat(url, "/lock");

    SET_BASIC_CURL_CONFIG;
    curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, "DELETE");

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);

    CURL_CALL_ERROR_CHECK;
    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_events_by_org_list(const char *owner,
                             const gh_client_issues_req_opts_t *opts)
{
    gh_client_response_t *response = gh_client_response_new();
    
    if (owner == NULL) {
        response->err_msg = calloc(25, sizeof(char));
        strcpy(response->err_msg, "error: owner arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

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

    SET_BASIC_CURL_CONFIG;
    
    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);
    
    return response; 
}

gh_client_response_t*
gh_client_events_by_user_list(const char *user,
                              const gh_client_issues_req_opts_t *opts)
{
    gh_client_response_t *response = gh_client_response_new();
    
    if (user == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: user arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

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

    SET_BASIC_CURL_CONFIG;
    
    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);
    CURL_CALL_ERROR_CHECK;

    curl_slist_free_all(chunk);
    
    return response;    
}

gh_client_response_t*
gh_client_actions_billing_by_org(const char *org)
{
    gh_client_response_t *response = gh_client_response_new();

    if (org == NULL) {
        response->err_msg = calloc(24, sizeof(char));
        strcpy(response->err_msg, "error: org arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_ORGS_URL "/";
    strcat(url, org);
    strcat(url, "/settings/billing/actions");

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);

    CURL_CALL_ERROR_CHECK;
    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_metrics_community_profile(const char *owner, const char *repo)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/community/profile");

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);

    CURL_CALL_ERROR_CHECK;
    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_metrics_repository_clones(const char *owner, const char *repo,
                                    const char *interval)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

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

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);

    CURL_CALL_ERROR_CHECK;
    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_metrics_top_referral_paths(const char *owner, const char *repo)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/traffic/popular/paths");

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);

    CURL_CALL_ERROR_CHECK;
    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_metrics_top_referral_sources(const char *owner, const char *repo)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_REPO_URL;
    strcat(url, owner);
    strcat(url, "/");
    strcat(url, repo);
    strcat(url, "/traffic/popular/referrers");

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);

    CURL_CALL_ERROR_CHECK;
    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_metrics_page_views(const char *owner, const char *repo,
                             const char *interval)
{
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
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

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

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);

    CURL_CALL_ERROR_CHECK;
    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_codes_of_conduct_list()
{
    gh_client_response_t *response = gh_client_response_new();
    struct curl_slist *chunk = NULL;

    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_BASE_URL "/codes_of_conduct";

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);

    CURL_CALL_ERROR_CHECK;
    curl_slist_free_all(chunk);

    return response;
}

gh_client_response_t*
gh_client_code_of_conduct_get_by_key(const char *key)
{
    gh_client_response_t *response = gh_client_response_new();

    if (key == NULL) {
        response->err_msg = calloc(23, sizeof(char));
        strcpy(response->err_msg, "error: key arg is NULL");
        return response;
    }

    struct curl_slist *chunk = NULL;
    chunk = curl_slist_append(chunk, GH_REQ_JSON_HEADER);
    chunk = curl_slist_append(chunk, token_header);
    chunk = curl_slist_append(chunk, GH_REQ_VER_HEADER);
    chunk = curl_slist_append(chunk, GH_REQ_DEF_UA_HEADER);

    char url[DEFAULT_URL_SIZE] = GH_API_BASE_URL "/codes_of_conduct/";
    strcat(url, key);

    SET_BASIC_CURL_CONFIG;

    CURLcode res = curl_easy_perform(curl);
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response->resp_code);

    CURL_CALL_ERROR_CHECK;
    curl_slist_free_all(chunk);

    return response;
}

void
gh_client_free()
{
    curl_easy_cleanup(curl);
    curl_global_cleanup();
}
