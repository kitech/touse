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

#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include "unity.h"
#include "../github.h"

static gh_client_t *client = NULL;

void
setUp(void)
{
}

void
tearDown(void)
{
}

static void
get_test_repo(char *owner, size_t owner_size, char *repo, size_t repo_size)
{
    char *full = getenv("GITHUB_REPOSITORY");
    char *test_owner = getenv("GITHUB_TEST_OWNER");
    char *test_repo = getenv("GITHUB_TEST_REPO");

    owner[0] = '\0';
    repo[0] = '\0';

    if (test_owner != NULL && test_repo != NULL) {
        snprintf(owner, owner_size, "%s", test_owner);
        snprintf(repo, repo_size, "%s", test_repo);
        return;
    }

    if (full != NULL) {
        char *slash = strchr(full, '/');
        if (slash != NULL) {
            snprintf(owner, owner_size, "%.*s", (int)(slash - full), full);
            snprintf(repo, repo_size, "%s", slash + 1);
        }
    }
}

void
test_gh_client_set_user_agent(void)
{
    gh_client_options_t opts = {
        .token = getenv("GITHUB_TOKEN"),
        .user_agent = "test_user_agent",
        .verbose = 0,
        .timeout = 30,
    };
    gh_client_t *temp = gh_client_new(&opts);
    TEST_ASSERT_NOT_NULL(temp);
    gh_client_free(temp);
}

void
test_gh_client_octocat_says(void)
{
    gh_client_response_t *res = gh_client_octocat_says(client);

    TEST_ASSERT_NOT_NULL(res);

    gh_client_response_free(res);
}

void
test_gh_client_res_rate_limit(void)
{
    gh_client_response_t *res = gh_client_octocat_says(client);

    TEST_ASSERT_NOT_NULL(res);
    TEST_ASSERT_NOT_NULL(res->rate_limit_data);
    TEST_ASSERT_GREATER_OR_EQUAL_INT(0, res->rate_limit_data->limit);
    TEST_ASSERT_GREATER_OR_EQUAL_INT(0, res->rate_limit_data->remaining);
    TEST_ASSERT_GREATER_OR_EQUAL_INT(0, res->rate_limit_data->reset);
    TEST_ASSERT_GREATER_OR_EQUAL_INT(0, res->rate_limit_data->used);

    gh_client_response_free(res);
}

void
test_gh_client_repo_releases_list_nonpaginated(void)
{
    gh_client_response_t *res = gh_client_repo_releases_list(client,
                                                             "briandowns", "spinner", NULL);

    TEST_ASSERT_NOT_NULL(res);
    TEST_ASSERT_EQUAL_INT((int)strlen(res->next_link), 0);

    gh_client_response_free(res);
}

void
test_gh_client_repo_releases_list_paginated(void)
{
    gh_client_response_t *res = gh_client_repo_releases_list(client,
                                                             "rancher", "rke2", NULL);

    TEST_ASSERT_NOT_NULL(res);
    TEST_ASSERT_NOT_NULL(res->next_link);

    gh_client_response_free(res);
}

void
test_gh_client_repo_releases_latest(void)
{
    gh_client_response_t *res = gh_client_repo_releases_latest(client,
                                                               "briandowns", "spinner");

    TEST_ASSERT_NOT_NULL(res);
    TEST_ASSERT_EQUAL_INT(200, res->resp_code);

    gh_client_response_free(res);
}

void
test_gh_client_repo_release_by_id(void)
{
    gh_client_response_t *res = gh_client_repo_release_by_tag(client,
                                                              "briandowns",
                                                              "spinner",
                                                              "v1.23.1");

    TEST_ASSERT_NOT_NULL(res);
    TEST_ASSERT_EQUAL_INT(200, res->resp_code);

    gh_client_response_free(res);
}

void
test_gh_client_repo_release_assets_list(void)
{
    gh_client_response_t *res = gh_client_repo_release_assets_list(
        client, "rancher", "rke2", 182819936, NULL);

    TEST_ASSERT_NOT_NULL(res);
    TEST_ASSERT_EQUAL_INT(200, res->resp_code);

    gh_client_response_free(res);
}

void
test_gh_client_repo_release_asset_get(void)
{
    gh_client_response_t *res = gh_client_repo_release_asset_get(client,
                                                                 "rancher",
                                                                 "rke2",
                                                                 203030920);

    TEST_ASSERT_NOT_NULL(res);
    TEST_ASSERT_EQUAL_INT(200, res->resp_code);

    gh_client_response_free(res);
}

void
test_gh_client_repo_commits_list(void)
{
    gh_client_response_t *res = gh_client_repo_commits_list(client,
                                                            "briandowns",
                                                            "devops-testing",
                                                            NULL);

    TEST_ASSERT_NOT_NULL(res);
    TEST_ASSERT_EQUAL_INT(200, res->resp_code);

    gh_client_response_free(res);
}

void
test_gh_client_repo_commits_compare(void)
{}

void
test_gh_client_repo_pr_commits_list(void)
{}

void
test_gh_client_repo_branches_list(void)
{}

void
test_gh_client_repo_branch_get(void)
{}

void
test_gh_client_repo_pull_request_list(void)
{}

void
test_gh_client_repo_pull_request_get(void)
{}

void
test_gh_client_user_logged_in_get(void)
{}

void
test_gh_client_user_by_id_get(void)
{}

void
test_gh_client_user_by_id_hovercard_get(void)
{}

void
test_gh_client_user_blocked_list(void)
{}

void
test_gh_client_user_blocked_by_id(void)
{}

void
test_gh_client_user_followers_list(void)
{}

void
test_gh_client_repo_branch_create_orphan(void)
{
    char owner[128] = {0};
    char repo[128] = {0};
    char branch[64] = {0};
    int create_code = 0;
    gh_client_response_t *res = NULL;

    get_test_repo(owner, sizeof(owner), repo, sizeof(repo));
    if (owner[0] == '\0' || repo[0] == '\0') {
        printf("GITHUB_REPOSITORY or GITHUB_TEST_OWNER/GITHUB_TEST_REPO not set, skipping\n");
        return;
    }

    snprintf(branch, sizeof(branch), "libgithub-orphan-%ld-%d",
             (long)time(NULL), (int)getpid());

    res = gh_client_repo_branch_create_orphan(client, owner, repo, branch,
                                              "libgithub orphan test", NULL);
    TEST_ASSERT_NOT_NULL(res);
    create_code = res->resp_code;
    gh_client_response_free(res);

    if (create_code == 201) {
        res = gh_client_repo_branch_delete(client, owner, repo, branch);
        TEST_ASSERT_NOT_NULL(res);
        TEST_ASSERT_EQUAL_INT(204, res->resp_code);
        gh_client_response_free(res);
    }

    TEST_ASSERT_EQUAL_INT(201, create_code);
}

int
main(void)
{
    char *token = getenv("GITHUB_TOKEN");
    if (token == NULL || token[0] == '\0') {
        fprintf(stderr, "github token not set in environment or invalid\n");
        return 1;
    }

    gh_client_options_t opts = {
        .token = token,
        .user_agent = "bd-gh-c-lib-tests",
        .verbose = 0,
        .timeout = 30,
    };
    client = gh_client_new(&opts);
    if (client == NULL) {
        fprintf(stderr, "failed to create client\n");
        return 1;
    }

    UNITY_BEGIN();

    RUN_TEST(test_gh_client_set_user_agent);
    RUN_TEST(test_gh_client_octocat_says);
    RUN_TEST(test_gh_client_res_rate_limit);
    RUN_TEST(test_gh_client_repo_releases_list_nonpaginated);
    RUN_TEST(test_gh_client_repo_releases_list_paginated);
    RUN_TEST(test_gh_client_repo_releases_latest);
    RUN_TEST(test_gh_client_repo_release_by_id);
    RUN_TEST(test_gh_client_repo_release_assets_list);
    RUN_TEST(test_gh_client_repo_release_asset_get);
    RUN_TEST(test_gh_client_repo_commits_list);
    RUN_TEST(test_gh_client_repo_commits_compare);
    RUN_TEST(test_gh_client_repo_pr_commits_list);
    RUN_TEST(test_gh_client_repo_branches_list);
    RUN_TEST(test_gh_client_repo_branch_get);
    RUN_TEST(test_gh_client_repo_pull_request_list);
    RUN_TEST(test_gh_client_repo_pull_request_get);
    RUN_TEST(test_gh_client_user_logged_in_get);
    RUN_TEST(test_gh_client_user_by_id_get);
    RUN_TEST(test_gh_client_user_by_id_hovercard_get);
    RUN_TEST(test_gh_client_user_blocked_list);
    RUN_TEST(test_gh_client_user_blocked_by_id);
    RUN_TEST(test_gh_client_user_followers_list);
    RUN_TEST(test_gh_client_repo_branch_create_orphan);

    gh_client_free(client);

    return UNITY_END();
}
