module github

#flag -I@DIR/ -fPIC -lcurl
#flag @DIR/github.c
#include <curl/curl.h>
#include "@DIR/github.h"

fn C.curl_easy_setopt(curl voidptr, option int, ...) int
fn C.curl_easy_perform(curl voidptr) int
fn C.curl_easy_strerror(code int) &char

// 初始化
fn C.gh_client_init(token &char) int
fn C.gh_client_set_user_agent(ua &char)
fn C.gh_client_set_verbose(verbose int)
fn C.gh_client_free()
fn C.gh_client_response_free(res &Response)

// Octocat
fn C.gh_client_octocat_says() &Response

// Repo
fn C.gh_client_repo_list_by_org_name(owner &char, opts &ReqListOpts) &Response
fn C.gh_client_repo_get(owner &char, repo &char, opts &ReqListOpts) &Response
fn C.gh_client_repo_create(owner &char, data &char) &Response
fn C.gh_client_repo_create_personal(data &char) &Response
fn C.gh_client_repo_create_from_template(template_owner &char, template_repo &char, data &char) &Response
fn C.gh_client_repo_update(owner &char, repo &char, data &char) &Response
fn C.gh_client_repo_delete(owner &char, repo &char) &Response
fn C.gh_client_repo_languages_list(owner &char, repo &char, opts &ReqListOpts) &Response

// Release
fn C.gh_client_repo_releases_list(owner &char, repo &char, opts &ReqListOpts) &Response
fn C.gh_client_repo_releases_latest(owner &char, repo &char) &Response
fn C.gh_client_repo_release_by_tag(owner &char, repo &char, tag &char) &Response
fn C.gh_client_repo_release_by_id(owner &char, repo &char, id u32) &Response
fn C.gh_client_repo_release_create(owner &char, repo &char, data &char) &Response
fn C.gh_client_repo_release_update(owner &char, repo &char, id u32, data &char) &Response
fn C.gh_client_repo_release_delete(owner &char, repo &char, id u32) &Response
fn C.gh_client_repo_release_gen_notes(owner &char, repo &char, data &char) &Response

// Asset
fn C.gh_client_repo_release_assets_list(owner &char, repo &char, id u32, opts &ReqListOpts) &Response
fn C.gh_client_repo_release_asset_get(owner &char, repo &char, id u32) &Response
fn C.gh_client_repo_release_asset_update(owner &char, repo &char, asset_id u32, data &char) &Response
fn C.gh_client_repo_release_asset_delete(owner &char, repo &char, asset_id u32) &Response
fn C.gh_client_repo_release_asset_upload(upload_url &char, name &char, label &char, file_path &char) &Response

// Commits
fn C.gh_client_repo_stargasers_list(owner &char, repo &char, opts &CommitsListOpts) &Response
fn C.gh_client_repo_commits_list(owner &char, repo &char, opts &CommitsListOpts) &Response
fn C.gh_client_repo_commit_get(owner &char, repo &char, sha &char) &Response
fn C.gh_client_repo_commits_compare(owner &char, repo &char, base &char, head &char) &Response
fn C.gh_client_repo_pr_commits_list(owner &char, repo &char, sha &char, opts &ReqListOpts) &Response

// Branch
fn C.gh_client_repo_branches_list(owner &char, repo &char, opts &ReqListOpts) &Response
fn C.gh_client_repo_branch_get(owner &char, repo &char, branch &char) &Response
fn C.gh_client_repo_branch_rename(owner &char, repo &char, branch &char, data &char) &Response
fn C.gh_client_repo_branch_sync_upstream(owner &char, repo &char, data &char) &Response
fn C.gh_client_repo_branch_merge(owner &char, repo &char, data &char) &Response
fn C.gh_client_repo_branch_create(owner &char, repo &char, branch &char, sha &char) &Response
fn C.gh_client_repo_branch_delete(owner &char, repo &char, branch &char) &Response
fn C.gh_client_repo_branch_create_orphan(owner &char, repo &char, branch &char, message &char, tree_json &char) &Response

// Git Data
fn C.gh_client_repo_git_blob_create(owner &char, repo &char, data &char) &Response
fn C.gh_client_repo_git_blob_get(owner &char, repo &char, sha &char) &Response
fn C.gh_client_repo_git_tree_create(owner &char, repo &char, data &char) &Response
fn C.gh_client_repo_git_tree_get(owner &char, repo &char, sha &char, recursive bool) &Response
fn C.gh_client_repo_git_commit_create(owner &char, repo &char, data &char) &Response
fn C.gh_client_repo_git_commit_get(owner &char, repo &char, sha &char) &Response
fn C.gh_client_repo_git_ref_create(owner &char, repo &char, data &char) &Response
fn C.gh_client_repo_git_ref_delete(owner &char, repo &char, ref_name &char) &Response
fn C.gh_client_repo_git_ref_get(owner &char, repo &char, ref_name &char) &Response
fn C.gh_client_repo_git_ref_matching_list(owner &char, repo &char, ref_name &char) &Response
fn C.gh_client_repo_git_ref_update(owner &char, repo &char, ref_name &char, data &char) &Response
fn C.gh_client_repo_git_tag_create(owner &char, repo &char, data &char) &Response
fn C.gh_client_repo_git_tag_get(owner &char, repo &char, sha &char) &Response

// Pull Request
fn C.gh_client_repo_pull_request_list(owner &char, repo &char, opts &PullReqOpts) &Response
fn C.gh_client_repo_pull_request_get(owner &char, repo &char, id u32, opts &PullReqOpts) &Response
fn C.gh_client_repo_pull_request_create(owner &char, repo &char, data &char) &Response
fn C.gh_client_repo_pull_request_update(owner &char, repo &char, id u32, data &char) &Response
fn C.gh_client_repo_pull_request_files_list(owner &char, repo &char, id u32, opts &ReqListOpts) &Response
fn C.gh_client_repo_pull_request_merged_get(owner &char, repo &char, id u32) &Response
fn C.gh_client_repo_pull_request_merge(owner &char, repo &char, id u32, data &char) &Response

// User
fn C.gh_client_user_logged_in_get() &Response
fn C.gh_client_user_by_id_get(username &char) &Response
fn C.gh_client_user_by_id_hovercard_get(username &char) &Response
fn C.gh_client_user_blocked_list(opts &ReqListOpts) &Response
fn C.gh_client_user_blocked_by_id(username &char) &Response
fn C.gh_client_user_block_by_id(username &char) &Response
fn C.gh_client_user_unblock_by_id(username &char) &Response
fn C.gh_client_user_followers_list(opts &ReqListOpts) &Response
fn C.gh_client_user_rate_limit_info() &Response
fn C.gh_client_user_stars_list(user &char, opts &ReqListOpts) &Response
fn C.gh_client_user_repositories_list(user &char, opts &ReqListOpts) &Response

// Issues
fn C.gh_client_issues_for_user_list(opts &IssuesReqOpts) &Response
fn C.gh_client_issues_by_repo_list(owner &char, repo &char, opts &IssuesReqOpts) &Response
fn C.gh_client_issue_create(owner &char, repo &char, data &char) &Response
fn C.gh_client_issue_get(owner &char, repo &char, id u32) &Response
fn C.gh_client_issue_update(owner &char, repo &char, id u32, data &char) &Response
fn C.gh_client_issue_lock(owner &char, repo &char, id u32, data &char) &Response
fn C.gh_client_issue_unlock(owner &char, repo &char, id u32) &Response

// Events
fn C.gh_client_events_by_org_list(owner &char, opts &IssuesReqOpts) &Response
fn C.gh_client_events_by_user_list(user &char, opts &IssuesReqOpts) &Response

// Actions
fn C.gh_client_actions_billing_by_org(org &char) &Response

// Metrics
fn C.gh_client_metrics_community_profile(owner &char, repo &char) &Response
fn C.gh_client_metrics_repository_clones(owner &char, repo &char, interval &char) &Response
fn C.gh_client_metrics_top_referral_paths(owner &char, repo &char) &Response
fn C.gh_client_metrics_top_referral_sources(owner &char, repo &char) &Response
fn C.gh_client_metrics_page_views(owner &char, repo &char, interval &char) &Response

// Codes of conduct
fn C.gh_client_codes_of_conduct_list() &Response
fn C.gh_client_code_of_conduct_get_by_key(key &char) &Response

pub struct RateLimitData {
    limit      u64
    remaining  u64
    reset      u64
    used       u64
    resource   &char
}

pub struct ReqListOpts {
    per_page  u32
    page_url  &char
}

pub struct ReqListCursorOpts {
    page_url &char
    first   u32
    last    u32
    after   &char
    before  &char
    cursor  &char
}

pub struct CommitsListOpts {
    sha      &char
    path     &char
    author   &char
    committer &char
    since    &char
    until    &char
    per_page u32
    page_url &char
}

pub struct PullReqOpts {
    state    u32
    order   u32
    per_page u32
    page_url [2048]char
}

pub struct IssuesReqOpts {
    state    u32
    order   u32
    filter  u32
    sort    u32
    per_page u32
    assignee &char
    creator  &char
    mention  &char
    labels  &char
    page_url &char
    since   &char
    collab  bool
    orgs    bool
    owned   bool
    pulls   bool
}

pub enum ItemListState {
    opened = 0
    closed = 1
    merged = 2
    all = 3
}

pub enum ItemListOrder {
    desc = 0
    asc = 1
}

pub enum IssueFilters {
    assigned = 0
    created = 1
    mentioned = 2
    subscribed = 3
    repos = 4
    all = 5
}

pub enum IssueSortOptions {
    created = 0
    updated = 1
    comments = 2
}

pub struct Response {
    pub:
    resp      &char
    err_msg   &char
    size      usize
    resp_code u16
    first_link [2048]char
    next_link  [2048]char
    prev_link  [2048]char
    last_link  [2048]char
    rate_limit_data &RateLimitData
}

// GitHub API Release 相关结构体

// Simple User (用于author和uploader)
pub struct User {
pub:
    login        string
    id           int
    node_id      string
    avatar_url   string
    html_url     string
}

// Release Asset
pub struct ReleaseAsset {
pub:
    url                  string
    browser_download_url string
    id                   int
    node_id              string
    name                 string
    label                string
    state                string
    content_type         string
    size                 int
    digest              string
    download_count       int
    created_at           string
    updated_at           string
    uploader           User
}

// Release
pub struct Release {
pub:
    url              string
    html_url         string
    assets_url       string
    upload_url       string
    tarball_url     string
    zipball_url     string
    id               int
    node_id          string
    tag_name         string
    target_commitish string
    name            string
    body            string
    draft            bool
    prerelease       bool
    created_at      string
    published_at    string
    author          User
    assets         []ReleaseAsset
}

fn cstring_to_string(cstr &char) string {
    if isnil(cstr) {
        return ''
    }
    return unsafe { tos_clone(&u8(cstr)) }
}

// 初始化/释放
pub fn init(token string) int {
    return C.gh_client_init(&char(token.str))
}

pub fn set_user_agent(ua string) {
    C.gh_client_set_user_agent(&char(ua.str))
}

pub fn free() {
    C.gh_client_free()
}

pub fn response_free(res &Response) {
    C.gh_client_response_free(res)
}

// 是否成功（2xx）
pub fn (r &Response) ok() bool {
    if isnil(r) {
        return false
    }
    return r.resp_code >= 200 && r.resp_code < 300
}

// 返回 err_msg，无错误时为空字符串
pub fn (r &Response) err() string {
    if isnil(r) {
        return 'response is nil'
    }
    return cstring_to_string(r.err_msg)
}

pub fn (r &Response) str() string {
    if isnil(r) {
        return ''
    }
    return cstring_to_string(r.resp)
}

// 去掉curl返回的&前缀
pub fn strip_prefix(json_str string) string {
    if json_str.len > 0 && json_str[0] == `&` {
        return json_str[1..]
    }
    return json_str
}

// Git Data 薄封装
pub fn repo_git_blob_create(owner string, repo string, data string) &Response {
    return C.gh_client_repo_git_blob_create(&char(owner.str), &char(repo.str), &char(data.str))
}

pub fn repo_git_tree_create(owner string, repo string, data string) &Response {
    return C.gh_client_repo_git_tree_create(&char(owner.str), &char(repo.str), &char(data.str))
}

pub fn repo_git_commit_create(owner string, repo string, data string) &Response {
    return C.gh_client_repo_git_commit_create(&char(owner.str), &char(repo.str), &char(data.str))
}

pub fn repo_git_ref_create(owner string, repo string, data string) &Response {
    return C.gh_client_repo_git_ref_create(&char(owner.str), &char(repo.str), &char(data.str))
}

pub fn repo_git_ref_delete(owner string, repo string, ref_name string) &Response {
    return C.gh_client_repo_git_ref_delete(&char(owner.str), &char(repo.str), &char(ref_name.str))
}

// 孤儿分支薄封装
pub fn branch_create_orphan(owner string, repo string, branch string, message string, tree_json string) &Response {
    return C.gh_client_repo_branch_create_orphan(&char(owner.str), &char(repo.str), &char(branch.str), &char(message.str), &char(tree_json.str))
}
