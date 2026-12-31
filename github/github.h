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

#ifdef __cplusplus
extern "C" {
#endif
 
#ifndef __CLIENT_H
#define __CLIENT_H
 
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/types.h>
 
#define GH_CLIENT_USER_BLOCKED_CODE     204
#define GH_CLIENT_USER_NOT_BLOCKED_CODE 404

#define GH_CLIENT_PER_PAGE_MAX 100

#define GH_API_BASE_URL   "https://api.github.com"
#define GH_API_ORGS_URL   GH_API_BASE_URL "/orgs"
#define GH_API_ORG_URL    GH_API_BASE_URL "/org"
#define GH_API_REPO_URL   GH_API_BASE_URL "/repos/"
#define GH_API_USER_URL   GH_API_BASE_URL "/user"
#define GH_API_USERS_URL  GH_API_BASE_URL "/users/"
#define GH_API_ISSUE_URL  GH_API_BASE_URL "/issue"
#define GH_API_ISSUES_URL GH_API_BASE_URL "/issues"
#define GH_API_SEARCH_REPOS_URL GH_API_BASE_URL "/search/repositories"

#define GH_MAX_URL_LEN 2048

/**
 * Contains the rate limit information returned from each API call.
 */
typedef struct {
    uint64_t limit;
    uint64_t remaining;
    uint64_t reset;
    uint64_t used;
    char *resource;
} gh_client_rate_limit_data_t;
 
/**
 * Default response structure returned for each call to the API. Contains the
 * API response, the response code, response size, any error code, and message
 * if applicable.
 */
typedef struct {
    char *resp;
    char *err_msg;
    size_t size;
    uint16_t resp_code;

    // pagination fields
    char first_link[GH_MAX_URL_LEN];
    char next_link[GH_MAX_URL_LEN];
    char prev_link[GH_MAX_URL_LEN];
    char last_link[GH_MAX_URL_LEN];

    // rate limit information
    gh_client_rate_limit_data_t *rate_limit_data;

    // download/retry details
    int64_t resume_from;
    int64_t bytes_written;
    int aborted_by_user;
    int retry_after; /* seconds, parsed from Retry-After */
} gh_client_response_t;

/**
 * Opaque client handle. Each client owns its own libcurl handle and
 * credentials, so one process may create a separate client per GitHub
 * account. A client must only be used by one thread at a time.
 */
typedef struct gh_client gh_client_t;

/**
 * Immutable configuration used when creating a client. The token and user
 * agent are copied, so the caller keeps ownership of the passed strings.
 */
typedef struct {
    const char *token;
    const char *user_agent;
    int verbose;
    long timeout; /* total request timeout in seconds, 0 uses libcurl default */

    /* Proxy handling.
     * proxy == NULL  : let libcurl use http_proxy/https_proxy/all_proxy
     * proxy == ""    : explicitly disable any proxy
     * proxy == "..." : use this proxy URL (scheme selects the type)
     */
    const char *proxy;
    const char *no_proxy;
    const char *proxy_userpwd; /* optional "user:password" */
} gh_client_options_t;

/**
 * Direction of a transfer reported to the progress callback.
 */
enum gh_progress_direction {
    GH_PROGRESS_DOWNLOAD = 0,
    GH_PROGRESS_UPLOAD   = 1
};

/**
 * Progress snapshot passed to gh_client_progress_cb_t. Offsets are absolute:
 * for resumed downloads, current/total already include the resume offset.
 * total_known is 0 until the peer reports a total size.
 */
typedef struct {
    int64_t total;
    int64_t current;
    int64_t offset;
    int direction;
    int total_known;
    int attempt;
    int max_attempts;
} gh_client_progress_t;

/**
 * Progress callback. Return 0 to continue, non-zero to abort the transfer.
 * It runs on the thread that called the request function.
 */
typedef int (*gh_client_progress_cb_t)(const gh_client_progress_t *progress,
                                       void *userdata);

/**
 * Retry policy. max_attempts includes the first attempt; set it to 1 to
 * disable retries. A zero-initialized policy, or a NULL options pointer,
 * selects the defaults (3 attempts).
 */
typedef struct {
    int max_attempts;
    int base_delay_ms;
    int max_delay_ms;
} gh_client_retry_opts_t;

/**
 * Options for downloading a GitHub API URL to a file.
 * accept is a media type such as "application/vnd.github.raw+json"; NULL
 * selects application/vnd.github+json.
 */
typedef struct {
    const char *dest_path;
    const char *accept;
    int resume;
    gh_client_retry_opts_t retry;
} gh_client_download_opts_t;

/**
 * Write callback used by gh_client_download_to_sink. Return 0 on success and
 * non-zero to abort. The data pointer is only valid for the duration of the
 * call.
 */
typedef int (*gh_client_write_cb_t)(void *userdata, const char *data,
                                    size_t len);

/**
 * Caller-provided destination for gh_client_download_to_sink.
 */
typedef struct {
    void *userdata;
    gh_client_write_cb_t write;
} gh_client_sink_t;

/**
 * Options for streaming uploads.
 */
typedef struct {
    gh_client_retry_opts_t retry;
} gh_client_upload_opts_t;

/**
 * Repository archive formats.
 */
enum gh_archive_format {
    GH_ARCHIVE_TARBALL = 0,
    GH_ARCHIVE_ZIPBALL = 1
};

/**
 * Reference kind for gh_client_repo_archive_download_web.
 */
enum gh_archive_ref_kind {
    GH_ARCHIVE_REF_BRANCH = 0,
    GH_ARCHIVE_REF_TAG    = 1,
    GH_ARCHIVE_REF_COMMIT = 2
};

/**
 * Contains the states to choose from when listing objects.
 */
enum gh_item_list_state {
    GH_ITEM_STATE_OPENED = 0,
    GH_ITEM_STATE_CLOSED = 1,
    GH_ITEM_STATE_MERGED = 2,
    GH_ITEM_STATE_ALL    = 3
};

/**
 * Contains order options when listing objects.
 */
enum gh_item_list_order {
    GH_ORDER_DESC = 0,
    GH_ORDER_ASC  = 1
};

/**
 * gh_issue_filters are used to filter out issues.
 */
enum gh_issue_filters {
    GH_ISSUE_FILTER_ASSIGNED   = 0, // default
    GH_ISSUE_FILTER_CREATED    = 1,
    GH_ISSUE_FILTER_MENTIONED  = 2,
    GH_ISSUE_FILTER_SUBSCRIBED = 3,
    GH_ISSUE_FILTER_REPOS      = 4,
    GH_ISSUE_FILTER_ALL        = 5
};

/**
 * gh_issue_sort_options are used to select the ordering of the returned
 * issues.
 */
enum gh_issue_sort_options {
    GH_ISSUE_SORT_CREATED  = 0, // default
    GH_ISSUE_SORT_UPDATED  = 1,
    GH_ISSUE_SORT_COMMENTS = 2
};

/**
 * Structure used to pass additional options when listing pull requests.
 */
typedef struct {
    enum gh_item_list_state state;
    enum gh_item_list_order order;
    unsigned int per_page;
    char page_url[GH_MAX_URL_LEN];
} gh_client_pull_req_opts_t;

/**
 * Structure used to pass additional options when listing issues.
 */
typedef struct {
    enum gh_item_list_state state;
    enum gh_item_list_order order;
    enum gh_issue_filters filter;
    enum gh_issue_sort_options sort;
    unsigned int per_page;
    char *assignee;
    char *creator;
    char *mention;
    char *labels;
    char *page_url;
    char *since; // expected format: YYYY-MM-DDTHH:MM:SSZ
    bool collab;
    bool orgs;
    bool owned;
    bool pulls;
} gh_client_issues_req_opts_t;

/**
 * Structure used to pass pagination settings.
 */
typedef struct {
    unsigned int per_page;
    char *page_url;
} gh_client_req_list_opts_t;

/**
 * Options for repository search (GET /search/repositories).
 * sort/order may be NULL; per_page/page 0 means omit.
 */
typedef struct {
    const char *sort;
    const char *order;
    unsigned int per_page;
    unsigned int page;
} gh_client_search_repositories_opts_t;

/**
 * Structure used to pass pagination settings.
 */
typedef struct {
    char *page_url;
    unsigned int first;
    unsigned int last;
    char *after;
    char *before;
    char *cursor;
} gh_client_req_list_cursor_opts_t;

/**
 * Structure used to pass additional options when listing commits.
 */
typedef struct {
    char *sha;
    char *path;
    char *author;
    char *committer;
    char *since;           // expected format: YYYY-MM-DDTHH:MM:SSZ
    char *until;           // expected format: YYYY-MM-DDTHH:MM:SSZ
    unsigned int per_page; // default: 30
    char *page_url;
} gh_client_commits_list_opts_t;

/**
 * Create a client for one account. Each client owns its own connection and
 * credentials, so a process may create one client per account. A client must
 * only be used by one thread at a time. Returns NULL on failure.
 */
gh_client_t*
gh_client_new(const gh_client_options_t *opts);

/**
 * Free a client and its connection.
 */
void
gh_client_free(gh_client_t *client);

/**
 * Enable or disable verbose libcurl output for this client.
 */
void
gh_client_set_verbose(gh_client_t *client, int verbose);

/**
 * Set the total request timeout in seconds for this client. A value of 0
 * leaves the libcurl default (no timeout).
 */
void
gh_client_set_timeout(gh_client_t *client, long timeout);

/**
 * Set the proxy URL for this client. NULL restores libcurl's environment
 * variable handling; an empty string disables proxying.
 */
void
gh_client_set_proxy(gh_client_t *client, const char *proxy);

/**
 * Set the comma separated list of hosts that bypass the proxy.
 */
void
gh_client_set_no_proxy(gh_client_t *client, const char *no_proxy);

/**
 * Set proxy credentials as "user:password".
 */
void
gh_client_set_proxy_userpwd(gh_client_t *client, const char *userpwd);

/**
 * Install a progress callback, or NULL to remove it. The callback runs on
 * the thread performing the request and must return 0 to continue.
 */
void
gh_client_set_progress_callback(gh_client_t *client,
                                gh_client_progress_cb_t cb,
                                void *userdata);

/**
 * Remove a previously installed progress callback.
 */
void
gh_client_clear_progress_callback(gh_client_t *client);

/**
 * Download an https://api.github.com/... URL into a file. The body is
 * streamed to disk, so this works for release assets, raw git blobs,
 * repository archives, commit diffs and any other large response.
 */
gh_client_response_t*
gh_client_download_to_file(gh_client_t *client, const char *url,
                           const gh_client_download_opts_t *opts);

/**
 * Download an https://api.github.com/... URL into a caller-provided sink.
 * Resume and retries are disabled because an arbitrary sink cannot be
 * rewound.
 */
gh_client_response_t*
gh_client_download_to_sink(gh_client_t *client, const char *url,
                           const gh_client_sink_t *sink,
                           const gh_client_download_opts_t *opts);

/**
 * Download any https:// URL without sending credentials. Intended for public
 * GitHub web endpoints such as raw.githubusercontent.com, archive/download
 * URLs on github.com, and commit/PR diff/patch URLs.
 */
gh_client_response_t*
gh_client_download_public(gh_client_t *client, const char *url,
                          const gh_client_download_opts_t *opts);

gh_client_response_t*
gh_client_repo_archive_download_web(gh_client_t *client, const char *owner,
    const char *repo, const char *ref, int ref_kind, int format,
    const gh_client_download_opts_t *opts);

gh_client_response_t*
gh_client_repo_contents_download_web(gh_client_t *client, const char *owner,
    const char *repo, const char *path, const char *ref,
    const gh_client_download_opts_t *opts);

gh_client_response_t*
gh_client_repo_commit_diff_download_web(gh_client_t *client,
    const char *owner, const char *repo, const char *sha,
    const gh_client_download_opts_t *opts);

gh_client_response_t*
gh_client_repo_commit_patch_download_web(gh_client_t *client,
    const char *owner, const char *repo, const char *sha,
    const gh_client_download_opts_t *opts);

gh_client_response_t*
gh_client_repo_compare_diff_download_web(gh_client_t *client,
    const char *owner, const char *repo, const char *base, const char *head,
    int patch, const gh_client_download_opts_t *opts);

gh_client_response_t*
gh_client_repo_pull_request_diff_download_web(gh_client_t *client,
    const char *owner, const char *repo, unsigned int number,
    int patch, const gh_client_download_opts_t *opts);

gh_client_response_t*
gh_client_repo_release_asset_download_web(gh_client_t *client,
    const char *owner, const char *repo, const char *tag,
    const char *asset_name, const gh_client_download_opts_t *opts);

/**
 * Download a release asset (binary content) to a file.
 */
gh_client_response_t*
gh_client_repo_release_asset_download(gh_client_t *client, const char *owner,
                                      const char *repo, unsigned int asset_id,
                                      const gh_client_download_opts_t *opts);

/**
 * Download a repository archive (tarball or zipball) to a file.
 */
gh_client_response_t*
gh_client_repo_archive_download(gh_client_t *client, const char *owner,
                                const char *repo, const char *ref,
                                int format,
                                const gh_client_download_opts_t *opts);

/**
 * Download the raw bytes of a git blob to a file.
 */
gh_client_response_t*
gh_client_repo_git_blob_download(gh_client_t *client, const char *owner,
                                 const char *repo, const char *sha,
                                 const gh_client_download_opts_t *opts);

/**
 * Download a commit diff to a file.
 */
gh_client_response_t*
gh_client_repo_commit_diff_download(gh_client_t *client, const char *owner,
                                    const char *repo, const char *ref,
                                    const gh_client_download_opts_t *opts);

/**
 * Download a commit patch to a file.
 */
gh_client_response_t*
gh_client_repo_commit_patch_download(gh_client_t *client, const char *owner,
                                     const char *repo, const char *ref,
                                     const gh_client_download_opts_t *opts);

/**
 * Download the raw contents of a repository file to a file.
 */
gh_client_response_t*
gh_client_repo_contents_download(gh_client_t *client, const char *owner,
                                 const char *repo, const char *path,
                                 const char *ref,
                                 const gh_client_download_opts_t *opts);

/**
 * Stream a local file into a new git blob, base64 encoding it on the fly.
 */
gh_client_response_t*
gh_client_repo_git_blob_create_from_file(gh_client_t *client, const char *owner,
                                         const char *repo,
                                         const char *file_path,
                                         const gh_client_upload_opts_t *opts);

/**
 * Upload a release asset with an explicit retry policy.
 */
gh_client_response_t*
gh_client_repo_release_asset_upload_ex(gh_client_t *client,
                                       const char *upload_url,
                                       const char *name, const char *label,
                                       const char *file_path,
                                       const gh_client_upload_opts_t *opts);

/**
 * Free the memory used in the client response.
 */
void
gh_client_response_free(gh_client_response_t *res);

/**
 * Return non-zero when the response carries a 2xx status code and no error.
 */
int
gh_client_response_ok(const gh_client_response_t *response);

/**
 * Retrieve an octocat response giving an interesitng saying. The response
 * memory needs to be freed by the caller.
 */
gh_client_response_t*
gh_client_octocat_says(gh_client_t *client);

/**
 * Retrieve a list of repos for the given organization. The response memory
 * needs to be freed by the caller. 
 */
gh_client_response_t*
gh_client_repo_list_by_org_name(gh_client_t *client, const char *owner,
                                const gh_client_req_list_opts_t *opts);

/**
 * Retrieves the details for the given repository.
 */
gh_client_response_t*
gh_client_repo_get(gh_client_t *client, const char *owner, const char *repo,
                   const gh_client_req_list_opts_t *opts);

/**
 * Search repositories using the client's credentials.
 * Response memory must be freed by the caller.
 */
gh_client_response_t*
gh_client_search_repositories(gh_client_t *client, const char *query,
                              const gh_client_search_repositories_opts_t *opts);

/**
 * Anonymous repository search; never sends Authorization.
 * Response memory must be freed by the caller.
 */
gh_client_response_t*
gh_client_search_repositories_public(const char *query,
                                     const gh_client_search_repositories_opts_t *opts);

/**
 * Create new repository in the given organization (owner).
 *
 * data argument must be JSON and include the "name" field.
 */
gh_client_response_t*
gh_client_repo_create(gh_client_t *client, const char *owner, const char *data);

/**
 * Create a repository for the authenticated user.
 *
 * data argument must be JSON and include the "name" field.
 */
gh_client_response_t*
gh_client_repo_create_personal(gh_client_t *client, const char *data);

/**
 * Create a repository from a template repository.
 *
 * data argument must be JSON and include the "name" field.
 */
gh_client_response_t*
gh_client_repo_create_from_template(gh_client_t *client, const char *template_owner,
                                    const char *template_repo,
                                    const char *data);

/**
 * Update a repository with the given data. The response memory needs to be
 * freed by the caller.
 * 
 * data argument must be JSON in the following format:
 * 
 * {"name":"Hello-World","description":"This is your first repository",
 *  "homepage":"https://github.com","private":true,"has_issues":true,
 *  "has_projects":true,"has_wiki":true}
 */
gh_client_response_t*
gh_client_repo_update(gh_client_t *client, const char *owner, const char *repo, const char *data);

/**
 * Delete a repository. The response memory needs to be freed by the caller.
 */
gh_client_response_t*
gh_client_repo_delete(gh_client_t *client, const char *owner, const char *repo);

/**
 * Lists languages used in the given repository. The response memory
 * needs to be freed by the caller. 
 */
gh_client_response_t*
gh_client_repo_languages_list(gh_client_t *client, const char *owner, const char *repo,
                              const gh_client_req_list_opts_t *opts);

/**
 * Retrieve a list of releases for the given repository. The response memory
 * needs to be freed by the caller. 
 */
gh_client_response_t*
gh_client_repo_releases_list(gh_client_t *client, const char *owner, const char *repo,
                             const gh_client_req_list_opts_t *opts);

/**
 * Retrieve the latest release for the given repository. The response memory
 * needs to be freed by the caller. 
 */
gh_client_response_t*
gh_client_repo_releases_latest(gh_client_t *client, const char *owner, const char *repo);

/**
 * Anonymous latest release lookup; never sends Authorization.
 * Response memory must be freed by the caller.
 */
gh_client_response_t*
gh_client_repo_releases_latest_public(const char *owner, const char *repo);

/**
 * Retrieve a release by the given tag. The response memory needs to be freed
 * by the caller. 
 */
gh_client_response_t*
gh_client_repo_release_by_tag(gh_client_t *client, const char *owner, const char *repo,
                              const char *tag);

/**
 * Retrieve a release by the given id. The response memory needs to be freed by
 * the caller. 
 */
gh_client_response_t*
gh_client_repo_release_by_id(gh_client_t *client, const char *owner, const char *repo,
                             const unsigned int id);

/**
 * Create a new release for the given repository and configuration. The
 * response memory needs to be freed by the caller.
 */
gh_client_response_t*
gh_client_repo_release_create(gh_client_t *client, const char *owner, const char *repo,
                              const char *data);

/**
 * Update a release for the given repository and configuration. The response
 * memory needs to be freed by the caller.
 * 
 * data argument must be JSON in the following format:
 * 
 * {"tag_name":"v1.0.0","target_commitish":"master","name":"v1.0.0",
 *  "body":"Description of the release","draft":false,"prerelease":false}
 */
gh_client_response_t*
gh_client_repo_release_update(gh_client_t *client, const char *owner, const char *repo,
                              const unsigned int id, const char *data);

/**
 * Delete a release for the given repository and configuration. The response
 * memory needs to be freed by the caller.
 */
gh_client_response_t*
gh_client_repo_release_delete(gh_client_t *client, const char *owner, const char *repo,
                              const unsigned int id);

/**
 * Generate release notes content for a release. The response memory needs to
 * be freed by the caller.
 * 
 * data argument must be JSON in the following format:
 * 
 * tag_name (required)
 * 
 * {"tag_name":"v1.0.0","target_commitish":"main","previous_tag_name":"v0.9.2",
 *  "configuration_file_path":".github/custom_release_config.yml"}
 */
gh_client_response_t*
gh_client_repo_release_gen_notes(gh_client_t *client, const char *owner, const char *repo,
                                 const char *data);

/**
 * List the assets on a release with the given. The response memory needs to be
 * freed by the caller.
 */
gh_client_response_t*
gh_client_repo_release_assets_list(gh_client_t *client, const char *owner, const char *repo,
                                   const unsigned int id,
                                   const gh_client_req_list_opts_t *opts);

/**
 * Retrieve a release asset for th given id. The response memory needs to be
 * freed by the caller.
 */
gh_client_response_t*
gh_client_repo_release_asset_get(gh_client_t *client, const char *owner, const char *repo,
                                  const unsigned int id);

/**
 * Update a release asset. The response memory needs to be
 * freed by the caller.
 */
gh_client_response_t*
gh_client_repo_release_asset_update(gh_client_t *client, const char *owner, const char *repo,
                                  const unsigned int asset_id,
                                  const char *data);

/**
 * Delete a release asset. The response memory needs to be
 * freed by the caller.
 */
gh_client_response_t*
gh_client_repo_release_asset_delete(gh_client_t *client, const char *owner, const char *repo,
                                 const unsigned int asset_id);

/**
 * Upload a release asset. The response memory needs to be
 * freed by the caller.
 */
gh_client_response_t*
gh_client_repo_release_asset_upload(gh_client_t *client, const char *upload_url, const char *name,
                                 const char *label, const char *file_path);

/**
 * Retrieve stargazers for a given repository. The response memory needs to be
 * freed by the caller.
 */
gh_client_response_t*
gh_client_repo_stargasers_list(gh_client_t *client, const char *owner, const char *repo,
                               const gh_client_commits_list_opts_t *opts);

/**
 * Retrieve commits for a given repository. The response memory needs to be
 * freed by the caller.
 */
gh_client_response_t*
gh_client_repo_commits_list(gh_client_t *client, const char *owner, const char *repo,
                            const gh_client_commits_list_opts_t *opts);

/**
 * Retrieve a single commit. The response memory needs to be freed by the
 * caller.
 */
gh_client_response_t*
gh_client_repo_commit_get(gh_client_t *client, const char *owner, const char *repo,
                          const char *sha);

/**
 * Compare 2 commits. The response memory needs to be freed by the caller.
 */
gh_client_response_t*
gh_client_repo_commits_compare(gh_client_t *client, const char *owner, const char *repo,
                               const char *base, const char *head);

/**
 * Retrieve the merged pull request that introduced the commit. The response
 * memory needs to be freed by the caller.
 */
gh_client_response_t*
gh_client_repo_pr_commits_list(gh_client_t *client, const char *owner, const char *repo,
                               const char *sha,
                               const gh_client_req_list_opts_t *opts);

/**
 * Retrieve a list of branches for the given repository in JSON format. The
 * response memory needs to be freed by the caller. 
 */
gh_client_response_t*
gh_client_repo_branches_list(gh_client_t *client, const char *owner, const char *repo,
                             const gh_client_req_list_opts_t *opts);

/**
 * Retrieve the given branch. The response memory needs to be freed by the
 * caller. 
 */
gh_client_response_t*
gh_client_repo_branch_get(gh_client_t *client, const char *owner, const char *repo,
                          const char *branch);

/**
 * Rename the given branch. The response memory needs to be freed by the
 * caller.
 * 
 * data argument must be JSON in the following format:
 * '{"new_name":"my_renamed_branch"}'
 */
gh_client_response_t*
gh_client_repo_branch_rename(gh_client_t *client, const char *owner, const char *repo,
                             const char *branch, const char *data);

/**
 * Sync the given branch in a fork to the given upstream. The response memory
 * needs to be freed by the caller. 
 * 
 * data argument must be JSON in the following format:
 * '{"branch":"<branch-name>"}'
 */
gh_client_response_t*
gh_client_repo_branch_sync_upstream(gh_client_t *client, const char *owner, const char *repo,
                                    const char *data);

/**
 * Merge a branch. The response memory needs to be freed by the caller. 
 * 
 * data argument must be JSON in the following format:
 * '{"base":"master","head":"cool_feature",
 *   "commit_message":"Shipped cool_feature!"}'
 */
gh_client_response_t*
gh_client_repo_branch_merge(gh_client_t *client, const char *owner, const char *repo,
                            const char *data);

/**
 * Create a branch at the given commit sha. This uses the Git Data API to
 * create the underlying "refs/heads/<branch>" reference. The response memory
 * needs to be freed by the caller.
 */
gh_client_response_t*
gh_client_repo_branch_create(gh_client_t *client, const char *owner, const char *repo,
                             const char *branch, const char *sha);

/**
 * Delete the given branch. This uses the Git Data API to delete the
 * underlying "refs/heads/<branch>" reference. The response memory needs to be
 * freed by the caller.
 */
gh_client_response_t*
gh_client_repo_branch_delete(gh_client_t *client, const char *owner, const char *repo,
                             const char *branch);

/**
 * Create a blob. The response memory needs to be freed by the caller.
 *
 * data argument must be JSON in the following format:
 * '{"content":"<base64-content>","encoding":"base64"}'
 */
gh_client_response_t*
gh_client_repo_git_blob_create(gh_client_t *client, const char *owner, const char *repo,
                               const char *data);

/**
 * Retrieve a blob by sha. The response memory needs to be freed by the caller.
 */
gh_client_response_t*
gh_client_repo_git_blob_get(gh_client_t *client, const char *owner, const char *repo,
                            const char *sha);

/**
 * Create a tree. The response memory needs to be freed by the caller.
 *
 * data argument must be JSON in the following format:
 * '{"tree":[{"path":"file.txt","mode":"100644","type":"blob",
 *   "sha":"<blob-sha>"}]}'
 */
gh_client_response_t*
gh_client_repo_git_tree_create(gh_client_t *client, const char *owner, const char *repo,
                               const char *data);

/**
 * Retrieve a tree by sha. Set recursive to true to retrieve the tree
 * recursively. The response memory needs to be freed by the caller.
 */
gh_client_response_t*
gh_client_repo_git_tree_get(gh_client_t *client, const char *owner, const char *repo,
                            const char *sha, bool recursive);

/**
 * Create a commit. An orphan commit is created when data contains
 * '"parents":[]'. The response memory needs to be freed by the caller.
 *
 * data argument must be JSON in the following format:
 * '{"message":"<message>","tree":"<tree-sha>","parents":[]}'
 */
gh_client_response_t*
gh_client_repo_git_commit_create(gh_client_t *client, const char *owner, const char *repo,
                                 const char *data);

/**
 * Retrieve a commit by sha. The response memory needs to be freed by the
 * caller.
 */
gh_client_response_t*
gh_client_repo_git_commit_get(gh_client_t *client, const char *owner, const char *repo,
                              const char *sha);

/**
 * Create a git reference. The response memory needs to be freed by the
 * caller.
 *
 * data argument must be JSON in the following format:
 * '{"ref":"refs/heads/my_branch","sha":"<commit-sha>"}'
 */
gh_client_response_t*
gh_client_repo_git_ref_create(gh_client_t *client, const char *owner, const char *repo,
                              const char *data);

/**
 * Delete a git reference. ref must be given without the "refs/" prefix, for
 * example "heads/my_branch" or "tags/my_tag". The response memory needs to be
 * freed by the caller.
 */
gh_client_response_t*
gh_client_repo_git_ref_delete(gh_client_t *client, const char *owner, const char *repo,
                              const char *ref);

/**
 * Retrieve a single git reference. ref must be given without the "refs/"
 * prefix, for example "heads/my_branch" or "tags/my_tag". The response memory
 * needs to be freed by the caller.
 */
gh_client_response_t*
gh_client_repo_git_ref_get(gh_client_t *client, const char *owner, const char *repo,
                           const char *ref);

/**
 * Retrieve all git references matching ref. ref may be a partial ref such as
 * "heads/feature" and must not include the "refs/" prefix. The response memory
 * needs to be freed by the caller.
 */
gh_client_response_t*
gh_client_repo_git_ref_matching_list(gh_client_t *client, const char *owner, const char *repo,
                                     const char *ref);

/**
 * Update a git reference. ref must be given without the "refs/" prefix, for
 * example "heads/my_branch". The response memory needs to be freed by the
 * caller.
 *
 * data argument must be JSON in the following format:
 * '{"sha":"<commit-sha>","force":false}'
 */
gh_client_response_t*
gh_client_repo_git_ref_update(gh_client_t *client, const char *owner, const char *repo,
                              const char *ref, const char *data);

/**
 * Create a tag. The response memory needs to be freed by the caller.
 *
 * data argument must be JSON in the following format:
 * '{"tag":"v1.0.0","message":"<message>","object":"<object-sha>",
 *   "type":"commit"}'
 */
gh_client_response_t*
gh_client_repo_git_tag_create(gh_client_t *client, const char *owner, const char *repo,
                              const char *data);

/**
 * Retrieve a tag by sha. The response memory needs to be freed by the caller.
 */
gh_client_response_t*
gh_client_repo_git_tag_get(gh_client_t *client, const char *owner, const char *repo,
                           const char *sha);

/**
 * Create an orphan branch, i.e. a branch that has no parent commits. This
 * performs the three Git Data API calls required by GitHub: create a tree,
 * create a commit with an empty parents array, and create the branch ref.
 * When tree_json is NULL or empty an empty tree ("[]") is used. The response
 * of the final ref creation is returned and needs to be freed by the caller.
 *
 * tree_json must be a JSON array in the following format:
 * '[{"path":"file.txt","mode":"100644","type":"blob",
 *   "sha":"<blob-sha>"}]'
 */
gh_client_response_t*
gh_client_repo_branch_create_orphan(gh_client_t *client, const char *owner, const char *repo,
                                    const char *branch, const char *message,
                                    const char *tree_json);

/**
 * Retrieve a list of open pull requests. The response memory needs to be freed
 * by the caller.
 */
gh_client_response_t*
gh_client_repo_pull_request_list(gh_client_t *client, const char *owner, const char *repo,
                                 const gh_client_pull_req_opts_t *opts);

/**
 * Retrieve 1 pull request by id. order option in opts will be ignored. The
 * response memory needs to be freed by the caller. 
 */
gh_client_response_t*
gh_client_repo_pull_request_get(gh_client_t *client, const char *owner, const char *repo,
                                const unsigned int id,
                                const gh_client_pull_req_opts_t *opts);

/**
 * Create a pull request. The response memory needs to be freed by the caller.
 *
 * data argument must be JSON in the following format:
 * '{"title":"<title>","head":"<branch>","base":"<branch>","body":"<body>"}'
 */
gh_client_response_t*
gh_client_repo_pull_request_create(gh_client_t *client, const char *owner, const char *repo,
                                   const char *data);

/**
 * Update a pull request. The response memory needs to be freed by the caller.
 *
 * data argument must be JSON in the following format:
 * '{"title":"<title>","body":"<body>","state":"open","base":"<branch>"}'
 */
gh_client_response_t*
gh_client_repo_pull_request_update(gh_client_t *client, const char *owner, const char *repo,
                                   const unsigned int id, const char *data);

/**
 * List the files changed in a pull request. The response memory needs to be
 * freed by the caller.
 */
gh_client_response_t*
gh_client_repo_pull_request_files_list(gh_client_t *client, const char *owner, const char *repo,
                                       const unsigned int id,
                                       const gh_client_req_list_opts_t *opts);

/**
 * Check if a pull request has been merged. The response code is 204 when the
 * pull request has been merged and 404 when it has not. The response memory
 * needs to be freed by the caller.
 */
gh_client_response_t*
gh_client_repo_pull_request_merged_get(gh_client_t *client, const char *owner, const char *repo,
                                       const unsigned int id);

/**
 * Merge a pull request. data may be NULL to use the API defaults. The response
 * memory needs to be freed by the caller.
 *
 * data argument must be JSON in the following format:
 * '{"commit_title":"<title>","commit_message":"<message>",
 *   "sha":"<sha>","merge_method":"merge"}'
 */
gh_client_response_t*
gh_client_repo_pull_request_merge(gh_client_t *client, const char *owner, const char *repo,
                                  const unsigned int id, const char *data);

/**
 * Retrieve account information for the user currently logged in. The response
 * memory needs to be freed by the caller.
 */
gh_client_response_t*
gh_client_user_logged_in_get(gh_client_t *client);

/**
 * Retrieve account information for the given username. The response memory
 * needs to be freed by the caller.
 */
gh_client_response_t*
gh_client_user_by_id_get(gh_client_t *client, const char *username);

/**
 * Retrieve hovercard for the given username. The response memory needs to be
 * freed by the caller.
 */
gh_client_response_t*
gh_client_user_by_id_hovercard_get(gh_client_t *client, const char *username);

/**
 * Retrieve a list of blocked users for the currently logged in user. The
 * response memory needs to be freed by the caller.
 */
gh_client_response_t*
gh_client_user_blocked_list(gh_client_t *client, const gh_client_req_list_opts_t *opts);

/**
 * Checks if the given username is blocked by the currently logged in user. If
 * the response code is 204, the given user is blocked but if the response code
 * is 404, the given user is not blocked. The response memory needs to be freed
 * by the caller.
 */
gh_client_response_t*
gh_client_user_blocked_by_id(gh_client_t *client, const char *username);

/**
 * Blocks a user by the given id. The response memory needs to be freed by the
 * caller.
 */
gh_client_response_t*
gh_client_user_block_by_id(gh_client_t *client, const char *username);

/**
 * Unblocks a user by the given id. The response memory needs to be freed by
 * the caller.
 */
gh_client_response_t*
gh_client_user_unblock_by_id(gh_client_t *client, const char *username);

/**
 * Retrieve the list of followers for the logged in user. The response memory
 * needs to be freed by the caller.
 */
gh_client_response_t*
gh_client_user_followers_list(gh_client_t *client, const gh_client_req_list_opts_t *opts);

/**
 * Retrieve rate limit information for the authenticated user. The response
 * memory needs to be freed by the caller.
 */
gh_client_response_t*
gh_client_user_rate_limit_info(gh_client_t *client);

/**
 * Retrieve the list of stars for the given user. The response memory needs to
 * be freed by the caller.
 */
gh_client_response_t*
gh_client_user_stars_list(gh_client_t *client, const char *user,
                          const gh_client_req_list_opts_t *opts);

                          /**
 * Retrieve the list of repositories for the given user. The response memory
 * needs to be freed by the caller.
 */
gh_client_response_t*
gh_client_user_repositories_list(gh_client_t *client, const char *user,
                                 const gh_client_req_list_opts_t *opts);

/**
 * List issues for the logged in user. The response memory needs to be freed by
 * the caller.
 */
gh_client_response_t*
gh_client_issues_for_user_list(gh_client_t *client, const gh_client_issues_req_opts_t *opts);

/**
 * List issues for the given repository. The response memory needs to be freed
 * by the caller.
 */
gh_client_response_t*
gh_client_issues_by_repo_list(gh_client_t *client, const char *owner, const char *repo,
                              const gh_client_issues_req_opts_t *opts);

/**
 * Create an issue. The response memory needs to be freed by the caller.
 *
 * data argument must be JSON in the following format:
 * 
 * title (required)
 * 
 * {"title":"Found a bug","body":"I'\''m having a problem with this.",
 *  "assignees":["octocat"],"milestone":1,"labels":["bug"]}
 */
gh_client_response_t*
gh_client_issue_create(gh_client_t *client, const char *owner, const char *repo, const char *data);

/**
 * Retrieve the issue based on the given id. The response memory needs to be
 * freed by the caller.
 */
gh_client_response_t*
gh_client_issue_get(gh_client_t *client, const char *owner, const char *repo,
                    const int unsigned id);

/**
 * Update the issue based on the given id. The response memory needs to be
 * freed by the caller.
 * 
 * data argument must be JSON in the following format:
 * 
 * {"title":"Found a bug","body":"I'\''m having a problem with this.",
 *  "assignees":["octocat"],"milestone":1,"state":"open","labels":["bug"]}
 */
gh_client_response_t*
gh_client_issue_update(gh_client_t *client, const char *owner, const char *repo,
                       const int unsigned id, const char *data);

/**
 * Lock an issue. The response memory needs to be freed by the caller.
 * 
 * data argument must be JSON in the following format:
 * 
 * {"lock_reason":"off-topic"}
 * 
 * The API only returns a status code and not a body. A successful call will
 * have a code of 204. Please reference the API docs for an exhaustive list of
 * status codes.
 */
gh_client_response_t*
gh_client_issue_lock(gh_client_t *client, const char *owner, const char *repo,
                     const int unsigned id, const char *data);

/**
 * Unlock an issue. The response memory needs to be freed by the caller.
 * 
 * The API only returns a status code and not a body. A successful call will
 * have a code of 204. Please reference the API docs for an exhaustive list of
 * status codes.
 */
gh_client_response_t*
gh_client_issue_unlock(gh_client_t *client, const char *owner, const char *repo,
                       const int unsigned id);

/**
 * List events for the given organization. The response memory needs to be
 * freed by the caller.
 */
gh_client_response_t*
gh_client_events_by_org_list(gh_client_t *client, const char *owner,
                             const gh_client_issues_req_opts_t *opts);

/**
 * List events for the given user. The response memory needs to be freed by the
 * caller.
 */
gh_client_response_t*
gh_client_events_by_user_list(gh_client_t *client, const char *user,
                              const gh_client_issues_req_opts_t *opts);

/**
 * Retrieve the action billing information for the given organization. The
 * response memory needs to be freed by the caller.
 */
gh_client_response_t*
gh_client_actions_billing_by_org(gh_client_t *client, const char *org);

/**
 * Retrieve all community metrics for the given repository.
 */
gh_client_response_t*
gh_client_metrics_community_profile(gh_client_t *client, const char *owner, const char *repo);

/**
 * Retrieve total number of clones and breakdown per day or week for the last
 * 14 days. Valid values for interval are: "day", "week".
 */
gh_client_response_t*
gh_client_metrics_repository_clones(gh_client_t *client, const char *owner, const char *repo,
                                    const char *interval);

/**
 * Retrieve the top 10 popular contents over the last 14 days.
 */
gh_client_response_t*
gh_client_metrics_top_referral_paths(gh_client_t *client, const char *owner, const char *repo);

/**
 * Retrieve the top referrers over the last 14 days.
 */
gh_client_response_t*
gh_client_metrics_top_referral_sources(gh_client_t *client, const char *owner, const char *repo);

/**
 * Retrieve total number of page views and breakdown per day or week for the
 * last 14 days. Valid values for interval are: "day", "week".
 */
gh_client_response_t*
gh_client_metrics_page_views(gh_client_t *client, const char *owner, const char *repo,
                             const char *interval);

/**
 * Retrieve all codes of conduct. The response memory needs to be freed by the
 * caller.
 */
gh_client_response_t*
gh_client_codes_of_conduct_list(gh_client_t *client);

/**
 * Retrieve a code of conduct by the given key. The response memory needs to be
 * freed by the caller.
 */
gh_client_response_t*
gh_client_code_of_conduct_get_by_key(gh_client_t *client, const char *key);

#endif /** end __CLIENT_H */
#ifdef __cplusplus
}
#endif
