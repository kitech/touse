module github

$if curlfp? {
	#flag -I@DIR/ -fPIC -lcurl-impersonate
} $else {
	#flag -I@DIR/ -fPIC -lcurl
}
#flag @DIR/github.c
#include <curl/curl.h>
#include "@DIR/github.h"

// 注意：不要在这里声明 C.curl_easy_setopt 的 C 可变参数版本。
// V 对同名 C 函数全程序只保留一份类型，后注册的会覆盖先注册的；写成
// `...` 会把第三个参数收敛成 int，导致 vcp/curlv、touse/webapi、
// touse/http/haplug 里按固定 voidptr 签名调用的代码全部报错。
// github.c 自身的 curl_easy_setopt 调用是 C 代码，不依赖这个 V 绑定；
// 若 V 侧确实需要调用它，正确写法是：
// fn C.curl_easy_setopt(curl voidptr, option int, value voidptr) int
fn C.curl_easy_perform(curl voidptr) int
fn C.curl_easy_strerror(code int) &char

// 客户端控制（libcurl 全局状态在库加载时自动初始化）
fn C.gh_client_new(opts voidptr) voidptr
fn C.gh_client_free(client voidptr)
fn C.gh_client_set_verbose(client voidptr, verbose int)
fn C.gh_client_set_timeout(client voidptr, timeout i64)
fn C.gh_client_response_free(res &Response)
fn C.gh_client_set_proxy(client voidptr, proxy &char)
fn C.gh_client_set_no_proxy(client voidptr, no_proxy &char)
fn C.gh_client_set_proxy_userpwd(client voidptr, userpwd &char)
fn C.gh_client_set_progress_callback(client voidptr, cb ProgressFn, userdata voidptr)
fn C.gh_client_clear_progress_callback(client voidptr)

// Streaming download / upload
fn C.gh_client_download_to_file(client voidptr, url &char, opts voidptr) &Response
fn C.gh_client_download_to_sink(client voidptr, url &char, sink voidptr, opts voidptr) &Response
fn C.gh_client_download_public(client voidptr, url &char, opts voidptr) &Response
fn C.gh_client_repo_archive_download_web(client voidptr, owner &char, repo &char, ref &char, ref_kind int, format int, opts voidptr) &Response
fn C.gh_client_repo_contents_download_web(client voidptr, owner &char, repo &char, path &char, ref &char, opts voidptr) &Response
fn C.gh_client_repo_commit_diff_download_web(client voidptr, owner &char, repo &char, sha &char, opts voidptr) &Response
fn C.gh_client_repo_commit_patch_download_web(client voidptr, owner &char, repo &char, sha &char, opts voidptr) &Response
fn C.gh_client_repo_compare_diff_download_web(client voidptr, owner &char, repo &char, base &char, head &char, patch int, opts voidptr) &Response
fn C.gh_client_repo_pull_request_diff_download_web(client voidptr, owner &char, repo &char, number u32, patch int, opts voidptr) &Response
fn C.gh_client_repo_release_asset_download_web(client voidptr, owner &char, repo &char, tag &char, asset_name &char, opts voidptr) &Response
fn C.gh_client_repo_release_asset_download(client voidptr, owner &char, repo &char, id u32, opts voidptr) &Response
fn C.gh_client_repo_archive_download(client voidptr, owner &char, repo &char, ref &char, format int, opts voidptr) &Response
fn C.gh_client_repo_git_blob_download(client voidptr, owner &char, repo &char, sha &char, opts voidptr) &Response
fn C.gh_client_repo_commit_diff_download(client voidptr, owner &char, repo &char, ref &char, opts voidptr) &Response
fn C.gh_client_repo_commit_patch_download(client voidptr, owner &char, repo &char, ref &char, opts voidptr) &Response
fn C.gh_client_repo_contents_download(client voidptr, owner &char, repo &char, path &char, ref &char, opts voidptr) &Response
fn C.gh_client_repo_git_blob_create_from_file(client voidptr, owner &char, repo &char, file_path &char, opts voidptr) &Response
fn C.gh_client_repo_release_asset_upload_ex(client voidptr, upload_url &char, name &char, label &char, file_path &char, opts voidptr) &Response

// Octocat
fn C.gh_client_octocat_says(client voidptr) &Response

// Repo
fn C.gh_client_repo_list_by_org_name(client voidptr, owner &char, opts &ReqListOpts) &Response
fn C.gh_client_repo_get(client voidptr, owner &char, repo &char, opts &ReqListOpts) &Response
fn C.gh_client_search_repositories(client voidptr, query &char, opts &SearchRepositoriesOpts) &Response
fn C.gh_client_search_repositories_public(query &char, opts &SearchRepositoriesOpts) &Response
fn C.gh_client_repo_create(client voidptr, owner &char, data &char) &Response
fn C.gh_client_repo_create_personal(client voidptr, data &char) &Response
fn C.gh_client_repo_create_from_template(client voidptr, template_owner &char, template_repo &char, data &char) &Response
fn C.gh_client_repo_update(client voidptr, owner &char, repo &char, data &char) &Response
fn C.gh_client_repo_delete(client voidptr, owner &char, repo &char) &Response
fn C.gh_client_repo_languages_list(client voidptr, owner &char, repo &char, opts &ReqListOpts) &Response

// Release
fn C.gh_client_repo_releases_list(client voidptr, owner &char, repo &char, opts &ReqListOpts) &Response
fn C.gh_client_repo_releases_latest(client voidptr, owner &char, repo &char) &Response
fn C.gh_client_repo_releases_latest_public(owner &char, repo &char) &Response
fn C.gh_client_repo_release_by_tag(client voidptr, owner &char, repo &char, tag &char) &Response
fn C.gh_client_repo_release_by_id(client voidptr, owner &char, repo &char, id u32) &Response
fn C.gh_client_repo_release_create(client voidptr, owner &char, repo &char, data &char) &Response
fn C.gh_client_repo_release_update(client voidptr, owner &char, repo &char, id u32, data &char) &Response
fn C.gh_client_repo_release_delete(client voidptr, owner &char, repo &char, id u32) &Response
fn C.gh_client_repo_release_gen_notes(client voidptr, owner &char, repo &char, data &char) &Response

// Asset
fn C.gh_client_repo_release_assets_list(client voidptr, owner &char, repo &char, id u32, opts &ReqListOpts) &Response
fn C.gh_client_repo_release_asset_get(client voidptr, owner &char, repo &char, id u32) &Response
fn C.gh_client_repo_release_asset_update(client voidptr, owner &char, repo &char, asset_id u32, data &char) &Response
fn C.gh_client_repo_release_asset_delete(client voidptr, owner &char, repo &char, asset_id u32) &Response
fn C.gh_client_repo_release_asset_upload(client voidptr, upload_url &char, name &char, label &char, file_path &char) &Response

// Commits
fn C.gh_client_repo_stargasers_list(client voidptr, owner &char, repo &char, opts &CommitsListOpts) &Response
fn C.gh_client_repo_commits_list(client voidptr, owner &char, repo &char, opts &CommitsListOpts) &Response
fn C.gh_client_repo_commit_get(client voidptr, owner &char, repo &char, sha &char) &Response
fn C.gh_client_repo_commits_compare(client voidptr, owner &char, repo &char, base &char, head &char) &Response
fn C.gh_client_repo_pr_commits_list(client voidptr, owner &char, repo &char, sha &char, opts &ReqListOpts) &Response

// Branch
fn C.gh_client_repo_branches_list(client voidptr, owner &char, repo &char, opts &ReqListOpts) &Response
fn C.gh_client_repo_branch_get(client voidptr, owner &char, repo &char, branch &char) &Response
fn C.gh_client_repo_branch_rename(client voidptr, owner &char, repo &char, branch &char, data &char) &Response
fn C.gh_client_repo_branch_sync_upstream(client voidptr, owner &char, repo &char, data &char) &Response
fn C.gh_client_repo_branch_merge(client voidptr, owner &char, repo &char, data &char) &Response
fn C.gh_client_repo_branch_create(client voidptr, owner &char, repo &char, branch &char, sha &char) &Response
fn C.gh_client_repo_branch_delete(client voidptr, owner &char, repo &char, branch &char) &Response
fn C.gh_client_repo_branch_create_orphan(client voidptr, owner &char, repo &char, branch &char, message &char, tree_json &char) &Response

// Git Data
fn C.gh_client_repo_git_blob_create(client voidptr, owner &char, repo &char, data &char) &Response
fn C.gh_client_repo_git_blob_get(client voidptr, owner &char, repo &char, sha &char) &Response
fn C.gh_client_repo_git_tree_create(client voidptr, owner &char, repo &char, data &char) &Response
fn C.gh_client_repo_git_tree_get(client voidptr, owner &char, repo &char, sha &char, recursive bool) &Response
fn C.gh_client_repo_git_commit_create(client voidptr, owner &char, repo &char, data &char) &Response
fn C.gh_client_repo_git_commit_get(client voidptr, owner &char, repo &char, sha &char) &Response
fn C.gh_client_repo_git_ref_create(client voidptr, owner &char, repo &char, data &char) &Response
fn C.gh_client_repo_git_ref_delete(client voidptr, owner &char, repo &char, ref_name &char) &Response
fn C.gh_client_repo_git_ref_get(client voidptr, owner &char, repo &char, ref_name &char) &Response
fn C.gh_client_repo_git_ref_matching_list(client voidptr, owner &char, repo &char, ref_name &char) &Response
fn C.gh_client_repo_git_ref_update(client voidptr, owner &char, repo &char, ref_name &char, data &char) &Response
fn C.gh_client_repo_git_tag_create(client voidptr, owner &char, repo &char, data &char) &Response
fn C.gh_client_repo_git_tag_get(client voidptr, owner &char, repo &char, sha &char) &Response

// Pull Request
fn C.gh_client_repo_pull_request_list(client voidptr, owner &char, repo &char, opts &PullReqOpts) &Response
fn C.gh_client_repo_pull_request_get(client voidptr, owner &char, repo &char, id u32, opts &PullReqOpts) &Response
fn C.gh_client_repo_pull_request_create(client voidptr, owner &char, repo &char, data &char) &Response
fn C.gh_client_repo_pull_request_update(client voidptr, owner &char, repo &char, id u32, data &char) &Response
fn C.gh_client_repo_pull_request_files_list(client voidptr, owner &char, repo &char, id u32, opts &ReqListOpts) &Response
fn C.gh_client_repo_pull_request_merged_get(client voidptr, owner &char, repo &char, id u32) &Response
fn C.gh_client_repo_pull_request_merge(client voidptr, owner &char, repo &char, id u32, data &char) &Response

// User
fn C.gh_client_user_logged_in_get(client voidptr) &Response
fn C.gh_client_user_by_id_get(client voidptr, username &char) &Response
fn C.gh_client_user_by_id_hovercard_get(client voidptr, username &char) &Response
fn C.gh_client_user_blocked_list(client voidptr, opts &ReqListOpts) &Response
fn C.gh_client_user_blocked_by_id(client voidptr, username &char) &Response
fn C.gh_client_user_block_by_id(client voidptr, username &char) &Response
fn C.gh_client_user_unblock_by_id(client voidptr, username &char) &Response
fn C.gh_client_user_followers_list(client voidptr, opts &ReqListOpts) &Response
fn C.gh_client_user_rate_limit_info(client voidptr) &Response
fn C.gh_client_user_stars_list(client voidptr, user &char, opts &ReqListOpts) &Response
fn C.gh_client_user_repositories_list(client voidptr, user &char, opts &ReqListOpts) &Response

// Issues
fn C.gh_client_issues_for_user_list(client voidptr, opts &IssuesReqOpts) &Response
fn C.gh_client_issues_by_repo_list(client voidptr, owner &char, repo &char, opts &IssuesReqOpts) &Response
fn C.gh_client_issue_create(client voidptr, owner &char, repo &char, data &char) &Response
fn C.gh_client_issue_get(client voidptr, owner &char, repo &char, id u32) &Response
fn C.gh_client_issue_update(client voidptr, owner &char, repo &char, id u32, data &char) &Response
fn C.gh_client_issue_lock(client voidptr, owner &char, repo &char, id u32, data &char) &Response
fn C.gh_client_issue_unlock(client voidptr, owner &char, repo &char, id u32) &Response

// Events
fn C.gh_client_events_by_org_list(client voidptr, owner &char, opts &IssuesReqOpts) &Response
fn C.gh_client_events_by_user_list(client voidptr, user &char, opts &IssuesReqOpts) &Response

// Actions
fn C.gh_client_actions_billing_by_org(client voidptr, org &char) &Response

// Metrics
fn C.gh_client_metrics_community_profile(client voidptr, owner &char, repo &char) &Response
fn C.gh_client_metrics_repository_clones(client voidptr, owner &char, repo &char, interval &char) &Response
fn C.gh_client_metrics_top_referral_paths(client voidptr, owner &char, repo &char) &Response
fn C.gh_client_metrics_top_referral_sources(client voidptr, owner &char, repo &char) &Response
fn C.gh_client_metrics_page_views(client voidptr, owner &char, repo &char, interval &char) &Response

// Codes of conduct
fn C.gh_client_codes_of_conduct_list(client voidptr) &Response
fn C.gh_client_code_of_conduct_get_by_key(client voidptr, key &char) &Response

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

pub struct SearchRepositoriesOpts {
    sort     &char
    order    &char
    per_page u32
    page     u32
}

pub fn default_search_repositories_opts() SearchRepositoriesOpts {
    return SearchRepositoriesOpts{
        sort: unsafe { nil }
        order: unsafe { nil }
        per_page: 0
        page: 0
    }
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
    resp      &char
    err_msg   &char
    size      usize
    resp_code u16
    first_link [2048]char
    next_link  [2048]char
    prev_link  [2048]char
    last_link  [2048]char
    rate_limit_data &RateLimitData
    resume_from     i64
    written         i64
    aborted_by_user int
    retry_after_secs int
}

// 传输进度（与 C 侧 gh_client_progress_t 布局一致）
pub struct Progress {
pub:
    total        i64
    current      i64
    offset       i64
    direction    int
    total_known  int
    attempt      int
    max_attempts int
}

// 返回 0 继续，非 0 中止
pub type ProgressFn = fn (p &Progress, userdata voidptr) int

// 返回 0 继续写入，非 0 中止下载
pub type SinkWriteFn = fn (userdata voidptr, data &char, len usize) int

pub struct Sink {
pub mut:
    userdata voidptr
    write    SinkWriteFn
}

// 与 C 侧 gh_client_sink_t 布局一致
struct CSink {
    userdata voidptr
    write    SinkWriteFn
}

pub fn new_sink(write SinkWriteFn, userdata voidptr) Sink {
    return Sink{
        write: write
        userdata: userdata
    }
}

pub struct RetryOpts {
pub mut:
    max_attempts  int
    base_delay_ms int
    max_delay_ms  int
}

pub struct DownloadOpts {
pub mut:
    dest_path string
    accept    string
    resume    int
    retry     RetryOpts
}

// 与 C 侧 gh_client_download_opts_t 布局一致
struct CDownloadOpts {
    dest_path &char
    accept    &char
    resume    int
    retry     RetryOpts
}

fn download_opts_to_c(opts &DownloadOpts) CDownloadOpts {
    return CDownloadOpts{
        dest_path: &char(opts.dest_path.str)
        accept: if opts.accept == '' { unsafe { nil } } else { &char(opts.accept.str) }
        resume: opts.resume
        retry: opts.retry
    }
}

pub struct UploadOpts {
pub mut:
    retry RetryOpts
}

pub fn new_download_opts(dest_path string, resume bool) DownloadOpts {
    return DownloadOpts{
        dest_path: dest_path
        resume: if resume { 1 } else { 0 }
    }
}

pub fn new_upload_opts(max_attempts int) UploadOpts {
    return UploadOpts{
        retry: RetryOpts{
            max_attempts: max_attempts
        }
    }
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

// 每个账号/线程一个 Client，各自独占连接与凭证
pub struct Client {
mut:
    ptr voidptr
}

// 与 C 侧 gh_client_options_t 布局一致
pub struct ClientOptions {
pub mut:
    token         &char
    user_agent    &char
    verbose       int
    timeout       i64
    proxy         &char
    no_proxy      &char
    proxy_userpwd &char
}

// 创建客户端：token 必填，user_agent 为空时由 C 侧回退默认值
pub fn new_client(token string, user_agent string) &Client {
    opts := ClientOptions{
        token: &char(token.str)
        user_agent: &char(user_agent.str)
        verbose: 0
        timeout: 0
        proxy: unsafe { nil }
        no_proxy: unsafe { nil }
        proxy_userpwd: unsafe { nil }
    }
    return &Client{
        ptr: C.gh_client_new(voidptr(&opts))
    }
}

// 使用完整选项创建客户端；C 侧会复制所有字符串
pub fn new_client_with_options(opts &ClientOptions) &Client {
    return &Client{
        ptr: C.gh_client_new(voidptr(opts))
    }
}

// 初始化一个可修改的 ClientOptions，所有字符串默认为空
pub fn default_client_options() ClientOptions {
    return ClientOptions{
        token: unsafe { nil }
        user_agent: unsafe { nil }
        verbose: 0
        timeout: 0
        proxy: unsafe { nil }
        no_proxy: unsafe { nil }
        proxy_userpwd: unsafe { nil }
    }
}

pub fn (c &Client) free() {
    if c.ptr != 0 {
        C.gh_client_free(c.ptr)
    }
}

pub fn (c &Client) set_verbose(verbose bool) {
    C.gh_client_set_verbose(c.ptr, if verbose { 1 } else { 0 })
}

// 0 表示使用 libcurl 默认（无超时）
pub fn (c &Client) set_timeout(seconds i64) {
    C.gh_client_set_timeout(c.ptr, seconds)
}

pub fn (c &Client) set_proxy(proxy string) {
    C.gh_client_set_proxy(c.ptr, &char(proxy.str))
}

// 恢复 libcurl 的环境变量代理行为
pub fn (c &Client) clear_proxy() {
    C.gh_client_set_proxy(c.ptr, unsafe { nil })
}

pub fn (c &Client) set_no_proxy(no_proxy string) {
    C.gh_client_set_no_proxy(c.ptr, &char(no_proxy.str))
}

pub fn (c &Client) set_proxy_userpwd(userpwd string) {
    C.gh_client_set_proxy_userpwd(c.ptr, &char(userpwd.str))
}

pub fn (c &Client) set_progress_callback(cb ProgressFn, userdata voidptr) {
    C.gh_client_set_progress_callback(c.ptr, cb, userdata)
}

pub fn (c &Client) clear_progress_callback() {
    C.gh_client_clear_progress_callback(c.ptr)
}

pub fn (r &Response) freeit() {
    if !isnil(r) {
        C.gh_client_response_free(r)
    }
}

// 是否成功（2xx）
pub fn (r &Response) ok() bool {
    if isnil(r) || !isnil(r.err_msg) {
        return false
    }
    return r.resp_code >= 200 && r.resp_code < 300
}

pub fn (r &Response) is_err() bool {
    return !r.ok()
}

// HTTP 状态码
pub fn (r &Response) code() int {
    if isnil(r) {
        return 0
    }
    return int(r.resp_code)
}

// 响应体大小
pub fn (r &Response) body_size() usize {
    if isnil(r) {
        return 0
    }
    return r.size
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

// 本次传输的起始偏移（续传时 > 0）
pub fn (r &Response) resumed_from() i64 {
    if isnil(r) {
        return 0
    }
    return r.resume_from
}

// 本次实际写入/上传的字节数
pub fn (r &Response) bytes_written() i64 {
    if isnil(r) {
        return 0
    }
    return r.written
}

// 是否被进度回调取消
pub fn (r &Response) aborted() bool {
    if isnil(r) {
        return false
    }
    return r.aborted_by_user != 0
}

pub fn (r &Response) retry_after() int {
    if isnil(r) {
        return 0
    }
    return r.retry_after_secs
}

// 去掉curl返回的&前缀
pub fn strip_prefix(json_str string) string {
    if json_str.len > 0 && json_str[0] == `&` {
        return json_str[1..]
    }
    return json_str
}

// Git Data 薄封装
pub fn (c &Client) repo_git_blob_create(owner string, repo string, data string) &Response {
    return C.gh_client_repo_git_blob_create(c.ptr, &char(owner.str), &char(repo.str), &char(data.str))
}

pub fn (c &Client) repo_git_tree_create(owner string, repo string, data string) &Response {
    return C.gh_client_repo_git_tree_create(c.ptr, &char(owner.str), &char(repo.str), &char(data.str))
}

pub fn (c &Client) repo_git_commit_create(owner string, repo string, data string) &Response {
    return C.gh_client_repo_git_commit_create(c.ptr, &char(owner.str), &char(repo.str), &char(data.str))
}

pub fn (c &Client) repo_git_ref_create(owner string, repo string, data string) &Response {
    return C.gh_client_repo_git_ref_create(c.ptr, &char(owner.str), &char(repo.str), &char(data.str))
}

pub fn (c &Client) repo_git_ref_delete(owner string, repo string, ref_name string) &Response {
    return C.gh_client_repo_git_ref_delete(c.ptr, &char(owner.str), &char(repo.str), &char(ref_name.str))
}

// 孤儿分支薄封装
pub fn (c &Client) branch_create_orphan(owner string, repo string, branch string, message string, tree_json string) &Response {
    return C.gh_client_repo_branch_create_orphan(c.ptr, &char(owner.str), &char(repo.str), &char(branch.str), &char(message.str), &char(tree_json.str))
}

pub fn (c &Client) octocat_says() &Response {
    return C.gh_client_octocat_says(c.ptr)
}

pub fn (c &Client) repo_list_by_org_name(owner string, opts &ReqListOpts) &Response {
    return C.gh_client_repo_list_by_org_name(c.ptr, &char(owner.str), opts)
}

pub fn (c &Client) repo_get(owner string, repo string, opts &ReqListOpts) &Response {
    return C.gh_client_repo_get(c.ptr, &char(owner.str), &char(repo.str), opts)
}

pub fn (c &Client) search_repositories(query string, opts &SearchRepositoriesOpts) &Response {
    return C.gh_client_search_repositories(c.ptr, &char(query.str), opts)
}

pub fn search_repositories_public(query string, opts &SearchRepositoriesOpts) &Response {
    return C.gh_client_search_repositories_public(&char(query.str), opts)
}

pub fn (c &Client) repo_create(owner string, data string) &Response {
    return C.gh_client_repo_create(c.ptr, &char(owner.str), &char(data.str))
}

pub fn (c &Client) repo_create_personal(data string) &Response {
    return C.gh_client_repo_create_personal(c.ptr, &char(data.str))
}

pub fn (c &Client) repo_create_from_template(template_owner string, template_repo string, data string) &Response {
    return C.gh_client_repo_create_from_template(c.ptr, &char(template_owner.str), &char(template_repo.str), &char(data.str))
}

pub fn (c &Client) repo_update(owner string, repo string, data string) &Response {
    return C.gh_client_repo_update(c.ptr, &char(owner.str), &char(repo.str), &char(data.str))
}

pub fn (c &Client) repo_delete(owner string, repo string) &Response {
    return C.gh_client_repo_delete(c.ptr, &char(owner.str), &char(repo.str))
}

pub fn (c &Client) repo_languages_list(owner string, repo string, opts &ReqListOpts) &Response {
    return C.gh_client_repo_languages_list(c.ptr, &char(owner.str), &char(repo.str), opts)
}

pub fn (c &Client) repo_releases_list(owner string, repo string, opts &ReqListOpts) &Response {
    return C.gh_client_repo_releases_list(c.ptr, &char(owner.str), &char(repo.str), opts)
}

pub fn (c &Client) repo_releases_latest(owner string, repo string) &Response {
    return C.gh_client_repo_releases_latest(c.ptr, &char(owner.str), &char(repo.str))
}

pub fn repo_releases_latest_public(owner string, repo string) &Response {
    return C.gh_client_repo_releases_latest_public(&char(owner.str), &char(repo.str))
}

pub fn (c &Client) repo_release_by_tag(owner string, repo string, tag string) &Response {
    return C.gh_client_repo_release_by_tag(c.ptr, &char(owner.str), &char(repo.str), &char(tag.str))
}

pub fn (c &Client) repo_release_by_id(owner string, repo string, id u32) &Response {
    return C.gh_client_repo_release_by_id(c.ptr, &char(owner.str), &char(repo.str), id)
}

pub fn (c &Client) repo_release_create(owner string, repo string, data string) &Response {
    return C.gh_client_repo_release_create(c.ptr, &char(owner.str), &char(repo.str), &char(data.str))
}

pub fn (c &Client) repo_release_update(owner string, repo string, id u32, data string) &Response {
    return C.gh_client_repo_release_update(c.ptr, &char(owner.str), &char(repo.str), id, &char(data.str))
}

pub fn (c &Client) repo_release_delete(owner string, repo string, id u32) &Response {
    return C.gh_client_repo_release_delete(c.ptr, &char(owner.str), &char(repo.str), id)
}

pub fn (c &Client) repo_release_gen_notes(owner string, repo string, data string) &Response {
    return C.gh_client_repo_release_gen_notes(c.ptr, &char(owner.str), &char(repo.str), &char(data.str))
}

pub fn (c &Client) repo_release_assets_list(owner string, repo string, id u32, opts &ReqListOpts) &Response {
    return C.gh_client_repo_release_assets_list(c.ptr, &char(owner.str), &char(repo.str), id, opts)
}

pub fn (c &Client) repo_release_asset_get(owner string, repo string, id u32) &Response {
    return C.gh_client_repo_release_asset_get(c.ptr, &char(owner.str), &char(repo.str), id)
}

pub fn (c &Client) repo_release_asset_update(owner string, repo string, asset_id u32, data string) &Response {
    return C.gh_client_repo_release_asset_update(c.ptr, &char(owner.str), &char(repo.str), asset_id, &char(data.str))
}

pub fn (c &Client) repo_release_asset_delete(owner string, repo string, asset_id u32) &Response {
    return C.gh_client_repo_release_asset_delete(c.ptr, &char(owner.str), &char(repo.str), asset_id)
}

pub fn (c &Client) repo_release_asset_upload(upload_url string, name string, label string, file_path string) &Response {
    return C.gh_client_repo_release_asset_upload(c.ptr, &char(upload_url.str), &char(name.str), &char(label.str), &char(file_path.str))
}

pub fn (c &Client) repo_stargasers_list(owner string, repo string, opts &CommitsListOpts) &Response {
    return C.gh_client_repo_stargasers_list(c.ptr, &char(owner.str), &char(repo.str), opts)
}

pub fn (c &Client) repo_commits_list(owner string, repo string, opts &CommitsListOpts) &Response {
    return C.gh_client_repo_commits_list(c.ptr, &char(owner.str), &char(repo.str), opts)
}

pub fn (c &Client) repo_commit_get(owner string, repo string, sha string) &Response {
    return C.gh_client_repo_commit_get(c.ptr, &char(owner.str), &char(repo.str), &char(sha.str))
}

pub fn (c &Client) repo_commits_compare(owner string, repo string, base string, head string) &Response {
    return C.gh_client_repo_commits_compare(c.ptr, &char(owner.str), &char(repo.str), &char(base.str), &char(head.str))
}

pub fn (c &Client) repo_pr_commits_list(owner string, repo string, sha string, opts &ReqListOpts) &Response {
    return C.gh_client_repo_pr_commits_list(c.ptr, &char(owner.str), &char(repo.str), &char(sha.str), opts)
}

pub fn (c &Client) repo_branches_list(owner string, repo string, opts &ReqListOpts) &Response {
    return C.gh_client_repo_branches_list(c.ptr, &char(owner.str), &char(repo.str), opts)
}

pub fn (c &Client) repo_branch_get(owner string, repo string, branch string) &Response {
    return C.gh_client_repo_branch_get(c.ptr, &char(owner.str), &char(repo.str), &char(branch.str))
}

pub fn (c &Client) repo_branch_rename(owner string, repo string, branch string, data string) &Response {
    return C.gh_client_repo_branch_rename(c.ptr, &char(owner.str), &char(repo.str), &char(branch.str), &char(data.str))
}

pub fn (c &Client) repo_branch_sync_upstream(owner string, repo string, data string) &Response {
    return C.gh_client_repo_branch_sync_upstream(c.ptr, &char(owner.str), &char(repo.str), &char(data.str))
}

pub fn (c &Client) repo_branch_merge(owner string, repo string, data string) &Response {
    return C.gh_client_repo_branch_merge(c.ptr, &char(owner.str), &char(repo.str), &char(data.str))
}

pub fn (c &Client) repo_branch_create(owner string, repo string, branch string, sha string) &Response {
    return C.gh_client_repo_branch_create(c.ptr, &char(owner.str), &char(repo.str), &char(branch.str), &char(sha.str))
}

pub fn (c &Client) repo_branch_delete(owner string, repo string, branch string) &Response {
    return C.gh_client_repo_branch_delete(c.ptr, &char(owner.str), &char(repo.str), &char(branch.str))
}

pub fn (c &Client) repo_git_blob_get(owner string, repo string, sha string) &Response {
    return C.gh_client_repo_git_blob_get(c.ptr, &char(owner.str), &char(repo.str), &char(sha.str))
}

pub fn (c &Client) repo_git_tree_get(owner string, repo string, sha string, recursive bool) &Response {
    return C.gh_client_repo_git_tree_get(c.ptr, &char(owner.str), &char(repo.str), &char(sha.str), recursive)
}

pub fn (c &Client) repo_git_commit_get(owner string, repo string, sha string) &Response {
    return C.gh_client_repo_git_commit_get(c.ptr, &char(owner.str), &char(repo.str), &char(sha.str))
}

pub fn (c &Client) repo_git_ref_get(owner string, repo string, ref_name string) &Response {
    return C.gh_client_repo_git_ref_get(c.ptr, &char(owner.str), &char(repo.str), &char(ref_name.str))
}

pub fn (c &Client) repo_git_ref_matching_list(owner string, repo string, ref_name string) &Response {
    return C.gh_client_repo_git_ref_matching_list(c.ptr, &char(owner.str), &char(repo.str), &char(ref_name.str))
}

pub fn (c &Client) repo_git_ref_update(owner string, repo string, ref_name string, data string) &Response {
    return C.gh_client_repo_git_ref_update(c.ptr, &char(owner.str), &char(repo.str), &char(ref_name.str), &char(data.str))
}

pub fn (c &Client) repo_git_tag_create(owner string, repo string, data string) &Response {
    return C.gh_client_repo_git_tag_create(c.ptr, &char(owner.str), &char(repo.str), &char(data.str))
}

pub fn (c &Client) repo_git_tag_get(owner string, repo string, sha string) &Response {
    return C.gh_client_repo_git_tag_get(c.ptr, &char(owner.str), &char(repo.str), &char(sha.str))
}

pub fn (c &Client) repo_pull_request_list(owner string, repo string, opts &PullReqOpts) &Response {
    return C.gh_client_repo_pull_request_list(c.ptr, &char(owner.str), &char(repo.str), opts)
}

pub fn (c &Client) repo_pull_request_get(owner string, repo string, id u32, opts &PullReqOpts) &Response {
    return C.gh_client_repo_pull_request_get(c.ptr, &char(owner.str), &char(repo.str), id, opts)
}

pub fn (c &Client) repo_pull_request_create(owner string, repo string, data string) &Response {
    return C.gh_client_repo_pull_request_create(c.ptr, &char(owner.str), &char(repo.str), &char(data.str))
}

pub fn (c &Client) repo_pull_request_update(owner string, repo string, id u32, data string) &Response {
    return C.gh_client_repo_pull_request_update(c.ptr, &char(owner.str), &char(repo.str), id, &char(data.str))
}

pub fn (c &Client) repo_pull_request_files_list(owner string, repo string, id u32, opts &ReqListOpts) &Response {
    return C.gh_client_repo_pull_request_files_list(c.ptr, &char(owner.str), &char(repo.str), id, opts)
}

pub fn (c &Client) repo_pull_request_merged_get(owner string, repo string, id u32) &Response {
    return C.gh_client_repo_pull_request_merged_get(c.ptr, &char(owner.str), &char(repo.str), id)
}

pub fn (c &Client) repo_pull_request_merge(owner string, repo string, id u32, data string) &Response {
    return C.gh_client_repo_pull_request_merge(c.ptr, &char(owner.str), &char(repo.str), id, &char(data.str))
}

pub fn (c &Client) user_logged_in_get() &Response {
    return C.gh_client_user_logged_in_get(c.ptr)
}

pub fn (c &Client) user_by_id_get(username string) &Response {
    return C.gh_client_user_by_id_get(c.ptr, &char(username.str))
}

pub fn (c &Client) user_by_id_hovercard_get(username string) &Response {
    return C.gh_client_user_by_id_hovercard_get(c.ptr, &char(username.str))
}

pub fn (c &Client) user_blocked_list(opts &ReqListOpts) &Response {
    return C.gh_client_user_blocked_list(c.ptr, opts)
}

pub fn (c &Client) user_blocked_by_id(username string) &Response {
    return C.gh_client_user_blocked_by_id(c.ptr, &char(username.str))
}

pub fn (c &Client) user_block_by_id(username string) &Response {
    return C.gh_client_user_block_by_id(c.ptr, &char(username.str))
}

pub fn (c &Client) user_unblock_by_id(username string) &Response {
    return C.gh_client_user_unblock_by_id(c.ptr, &char(username.str))
}

pub fn (c &Client) user_followers_list(opts &ReqListOpts) &Response {
    return C.gh_client_user_followers_list(c.ptr, opts)
}

pub fn (c &Client) user_rate_limit_info() &Response {
    return C.gh_client_user_rate_limit_info(c.ptr)
}

pub fn (c &Client) user_stars_list(user string, opts &ReqListOpts) &Response {
    return C.gh_client_user_stars_list(c.ptr, &char(user.str), opts)
}

pub fn (c &Client) user_repositories_list(user string, opts &ReqListOpts) &Response {
    return C.gh_client_user_repositories_list(c.ptr, &char(user.str), opts)
}

pub fn (c &Client) issues_for_user_list(opts &IssuesReqOpts) &Response {
    return C.gh_client_issues_for_user_list(c.ptr, opts)
}

pub fn (c &Client) issues_by_repo_list(owner string, repo string, opts &IssuesReqOpts) &Response {
    return C.gh_client_issues_by_repo_list(c.ptr, &char(owner.str), &char(repo.str), opts)
}

pub fn (c &Client) issue_create(owner string, repo string, data string) &Response {
    return C.gh_client_issue_create(c.ptr, &char(owner.str), &char(repo.str), &char(data.str))
}

pub fn (c &Client) issue_get(owner string, repo string, id u32) &Response {
    return C.gh_client_issue_get(c.ptr, &char(owner.str), &char(repo.str), id)
}

pub fn (c &Client) issue_update(owner string, repo string, id u32, data string) &Response {
    return C.gh_client_issue_update(c.ptr, &char(owner.str), &char(repo.str), id, &char(data.str))
}

pub fn (c &Client) issue_lock(owner string, repo string, id u32, data string) &Response {
    return C.gh_client_issue_lock(c.ptr, &char(owner.str), &char(repo.str), id, &char(data.str))
}

pub fn (c &Client) issue_unlock(owner string, repo string, id u32) &Response {
    return C.gh_client_issue_unlock(c.ptr, &char(owner.str), &char(repo.str), id)
}

pub fn (c &Client) events_by_org_list(owner string, opts &IssuesReqOpts) &Response {
    return C.gh_client_events_by_org_list(c.ptr, &char(owner.str), opts)
}

pub fn (c &Client) events_by_user_list(user string, opts &IssuesReqOpts) &Response {
    return C.gh_client_events_by_user_list(c.ptr, &char(user.str), opts)
}

pub fn (c &Client) actions_billing_by_org(org string) &Response {
    return C.gh_client_actions_billing_by_org(c.ptr, &char(org.str))
}

pub fn (c &Client) metrics_community_profile(owner string, repo string) &Response {
    return C.gh_client_metrics_community_profile(c.ptr, &char(owner.str), &char(repo.str))
}

pub fn (c &Client) metrics_repository_clones(owner string, repo string, interval string) &Response {
    return C.gh_client_metrics_repository_clones(c.ptr, &char(owner.str), &char(repo.str), &char(interval.str))
}

pub fn (c &Client) metrics_top_referral_paths(owner string, repo string) &Response {
    return C.gh_client_metrics_top_referral_paths(c.ptr, &char(owner.str), &char(repo.str))
}

pub fn (c &Client) metrics_top_referral_sources(owner string, repo string) &Response {
    return C.gh_client_metrics_top_referral_sources(c.ptr, &char(owner.str), &char(repo.str))
}

pub fn (c &Client) metrics_page_views(owner string, repo string, interval string) &Response {
    return C.gh_client_metrics_page_views(c.ptr, &char(owner.str), &char(repo.str), &char(interval.str))
}

pub fn (c &Client) codes_of_conduct_list() &Response {
    return C.gh_client_codes_of_conduct_list(c.ptr)
}

pub fn (c &Client) code_of_conduct_get_by_key(key string) &Response {
    return C.gh_client_code_of_conduct_get_by_key(c.ptr, &char(key.str))
}

// 通用流式下载：url 必须是 https://api.github.com/...
pub fn (c &Client) download_to_file(url string, opts &DownloadOpts) &Response {
    copts := download_opts_to_c(opts)
    return C.gh_client_download_to_file(c.ptr, &char(url.str), voidptr(&copts))
}

// 公共 web 下载：任意 https:// URL，不发送 token
pub fn (c &Client) download_public(url string, opts &DownloadOpts) &Response {
    copts := download_opts_to_c(opts)
    return C.gh_client_download_public(c.ptr, &char(url.str), voidptr(&copts))
}

pub fn (c &Client) repo_archive_download_web(owner string, repo string, ref string, ref_kind int, format int, dest_path string, resume bool) &Response {
    opts := DownloadOpts{
        dest_path: dest_path
        resume: if resume { 1 } else { 0 }
    }
    copts := download_opts_to_c(&opts)
    return C.gh_client_repo_archive_download_web(c.ptr, &char(owner.str), &char(repo.str), &char(ref.str), ref_kind, format, voidptr(&copts))
}

pub fn (c &Client) repo_contents_download_web(owner string, repo string, path string, ref string, dest_path string, resume bool) &Response {
    opts := DownloadOpts{
        dest_path: dest_path
        resume: if resume { 1 } else { 0 }
    }
    copts := download_opts_to_c(&opts)
    return C.gh_client_repo_contents_download_web(c.ptr, &char(owner.str), &char(repo.str), &char(path.str), &char(ref.str), voidptr(&copts))
}

pub fn (c &Client) repo_commit_diff_download_web(owner string, repo string, sha string, dest_path string, resume bool) &Response {
    opts := DownloadOpts{
        dest_path: dest_path
        resume: if resume { 1 } else { 0 }
    }
    copts := download_opts_to_c(&opts)
    return C.gh_client_repo_commit_diff_download_web(c.ptr, &char(owner.str), &char(repo.str), &char(sha.str), voidptr(&copts))
}

pub fn (c &Client) repo_commit_patch_download_web(owner string, repo string, sha string, dest_path string, resume bool) &Response {
    opts := DownloadOpts{
        dest_path: dest_path
        resume: if resume { 1 } else { 0 }
    }
    copts := download_opts_to_c(&opts)
    return C.gh_client_repo_commit_patch_download_web(c.ptr, &char(owner.str), &char(repo.str), &char(sha.str), voidptr(&copts))
}

pub fn (c &Client) repo_compare_diff_download_web(owner string, repo string, base string, head string, patch bool, dest_path string, resume bool) &Response {
    opts := DownloadOpts{
        dest_path: dest_path
        resume: if resume { 1 } else { 0 }
    }
    copts := download_opts_to_c(&opts)
    return C.gh_client_repo_compare_diff_download_web(c.ptr, &char(owner.str), &char(repo.str), &char(base.str), &char(head.str), if patch { 1 } else { 0 }, voidptr(&copts))
}

pub fn (c &Client) repo_pull_request_diff_download_web(owner string, repo string, number u32, patch bool, dest_path string, resume bool) &Response {
    opts := DownloadOpts{
        dest_path: dest_path
        resume: if resume { 1 } else { 0 }
    }
    copts := download_opts_to_c(&opts)
    return C.gh_client_repo_pull_request_diff_download_web(c.ptr, &char(owner.str), &char(repo.str), number, if patch { 1 } else { 0 }, voidptr(&copts))
}

pub fn (c &Client) repo_release_asset_download_web(owner string, repo string, tag string, asset_name string, dest_path string, resume bool) &Response {
    opts := DownloadOpts{
        dest_path: dest_path
        resume: if resume { 1 } else { 0 }
    }
    copts := download_opts_to_c(&opts)
    return C.gh_client_repo_release_asset_download_web(c.ptr, &char(owner.str), &char(repo.str), &char(tag.str), &char(asset_name.str), voidptr(&copts))
}

// 下载到调用方提供的 sink；resume/retry 会被忽略
pub fn (c &Client) download_to_sink(url string, sink &Sink, opts &DownloadOpts) &Response {
    csink := CSink{
        userdata: sink.userdata
        write: sink.write
    }
    copts := download_opts_to_c(opts)
    return C.gh_client_download_to_sink(c.ptr, &char(url.str), voidptr(&csink), voidptr(&copts))
}

pub fn (c &Client) repo_release_asset_download(owner string, repo string, id u32, dest_path string, resume bool) &Response {
    opts := DownloadOpts{
        dest_path: dest_path
        resume: if resume { 1 } else { 0 }
    }
    copts := download_opts_to_c(&opts)
    return C.gh_client_repo_release_asset_download(c.ptr, &char(owner.str), &char(repo.str), id, voidptr(&copts))
}

pub fn (c &Client) repo_archive_download(owner string, repo string, ref string, format int, dest_path string, resume bool) &Response {
    opts := DownloadOpts{
        dest_path: dest_path
        resume: if resume { 1 } else { 0 }
    }
    copts := download_opts_to_c(&opts)
    return C.gh_client_repo_archive_download(c.ptr, &char(owner.str), &char(repo.str), &char(ref.str), format, voidptr(&copts))
}

pub fn (c &Client) repo_git_blob_download(owner string, repo string, sha string, dest_path string, resume bool) &Response {
    opts := DownloadOpts{
        dest_path: dest_path
        resume: if resume { 1 } else { 0 }
    }
    copts := download_opts_to_c(&opts)
    return C.gh_client_repo_git_blob_download(c.ptr, &char(owner.str), &char(repo.str), &char(sha.str), voidptr(&copts))
}

pub fn (c &Client) repo_commit_diff_download(owner string, repo string, ref string, dest_path string, resume bool) &Response {
    opts := DownloadOpts{
        dest_path: dest_path
        resume: if resume { 1 } else { 0 }
    }
    copts := download_opts_to_c(&opts)
    return C.gh_client_repo_commit_diff_download(c.ptr, &char(owner.str), &char(repo.str), &char(ref.str), voidptr(&copts))
}

pub fn (c &Client) repo_commit_patch_download(owner string, repo string, ref string, dest_path string, resume bool) &Response {
    opts := DownloadOpts{
        dest_path: dest_path
        resume: if resume { 1 } else { 0 }
    }
    copts := download_opts_to_c(&opts)
    return C.gh_client_repo_commit_patch_download(c.ptr, &char(owner.str), &char(repo.str), &char(ref.str), voidptr(&copts))
}

pub fn (c &Client) repo_contents_download(owner string, repo string, path string, ref string, dest_path string, resume bool) &Response {
    opts := DownloadOpts{
        dest_path: dest_path
        resume: if resume { 1 } else { 0 }
    }
    copts := download_opts_to_c(&opts)
    return C.gh_client_repo_contents_download(c.ptr, &char(owner.str), &char(repo.str), &char(path.str), &char(ref.str), voidptr(&copts))
}

pub fn (c &Client) repo_release_asset_upload_ex(upload_url string, name string, label string, file_path string, opts &UploadOpts) &Response {
    return C.gh_client_repo_release_asset_upload_ex(c.ptr, &char(upload_url.str), &char(name.str), &char(label.str), &char(file_path.str), voidptr(opts))
}

pub fn (c &Client) repo_git_blob_create_from_file(owner string, repo string, file_path string, opts &UploadOpts) &Response {
    return C.gh_client_repo_git_blob_create_from_file(c.ptr, &char(owner.str), &char(repo.str), &char(file_path.str), voidptr(opts))
}

// 归档格式，传给 repo_archive_download 的 format 参数
pub const (
    archive_tarball    = 0
    archive_zipball    = 1
    archive_ref_branch = 0
    archive_ref_tag    = 1
    archive_ref_commit = 2
)
