# libgithub

[![Build and Deploy](https://github.com/briandowns/libgithub/actions/workflows/main.yml/badge.svg)](https://github.com/briandowns/libgithub/actions/workflows/compile_example.yml/badge.svg)

libgithub is a C client library for accessing the [Github REST API](https://docs.github.com/en) and has been tested on Linux (Debian variants), MacOS, and FreeBSD with GCC and Clang, amd64 and arm64 architectures.

## Usage

Each client owns its own libcurl handle and credentials, so a process may
connect to several GitHub accounts by creating one client per account. A
client must only be used by one thread at a time.

A token is required. The token and user agent are copied, so the caller keeps
ownership of the passed strings.

```c
gh_client_options_t opts = {
    .token = token,
    .user_agent = "my-app", /* NULL or empty uses the library default */
    .verbose = 0,
    .timeout = 30,          /* seconds; 0 uses the libcurl default */
};

gh_client_t *client = gh_client_new(&opts);
if (client == NULL) {
    fprintf(stderr, "failed to create client\n");
    return 1;
}
```

Global libcurl state is initialized automatically when the library loads; no
explicit global init call is required.

Settings can be changed per client at run time:

```c
gh_client_set_verbose(client, 1);
gh_client_set_timeout(client, 60);
```

Clean up after use.

```c
gh_client_free(client);
```

### Search repositories

`search_repositories_public()` searches public repositories anonymously
(no token/client required) and never sends `Authorization`:

```c
gh_client_search_repositories_opts_t opts = {
    .sort = "stars",
    .order = "desc",
    .per_page = 30,
};
gh_client_response_t *res =
    gh_client_search_repositories_public("ripgrep", &opts);
```

Authenticated clients can call
`gh_client_search_repositories(client, query, &opts)`.

In V:

```v
opts := github.default_search_repositories_opts()
res := github.search_repositories_public('ripgrep', &opts)
```

Anonymous latest release lookup:

```c
gh_client_response_t *res =
    gh_client_repo_releases_latest_public("owner", "repo");
```

```v
res := github.repo_releases_latest_public('owner', 'repo')
```

### Proxy

```c
gh_client_options_t opts = {
    .token = token,
    .proxy = "socks5h://127.0.0.1:1080",
    .no_proxy = "localhost,127.0.0.1",
    /* .proxy_userpwd = "user:pass", */
};
```

* `proxy == NULL` lets libcurl use `http_proxy`, `https_proxy`,
  `all_proxy`.
* `proxy == ""` explicitly disables proxying.
* The proxy URL scheme selects the type (`http://`, `https://`, `socks4://`,
  `socks5://`, `socks5h://`).

Runtime setters:

```c
gh_client_set_proxy(client, "http://proxy.example.com:8080");
gh_client_set_no_proxy(client, "localhost,127.0.0.1");
gh_client_set_proxy_userpwd(client, "user:pass");
```

### Progress

```c
static int
on_progress(const gh_client_progress_t *p, void *userdata)
{
    (void)userdata;
    if (p->total_known) {
        fprintf(stderr, "\r%lld/%lld", (long long)p->current,
                (long long)p->total);
    }
    return 0; /* non-zero aborts the transfer */
}

gh_client_set_progress_callback(client, on_progress, NULL);
```

* The callback runs on the thread that called the request function.
* `current` and `total` are absolute and already include resume offsets.
* `total_known == 0` means the size is not known yet.
* `attempt` / `max_attempts` identify the current retry.
* In V, pass a top-level function (closures cannot cross FFI); use `userdata`
  to carry state.

### Large downloads

```c
gh_client_download_opts_t dl = {
    .dest_path = "/tmp/repo.zip",
    .resume = 1,
    .retry = { .max_attempts = 3 },
};

gh_client_response_t *res = gh_client_repo_archive_download(
    client, "owner", "repo", "main", GH_ARCHIVE_ZIPBALL, &dl);
```

The generic core accepts any `https://api.github.com/...` URL:

```c
res = gh_client_download_to_file(client,
    "https://api.github.com/repos/owner/repo/git/trees/main?recursive=1",
    &dl);
```

Convenience wrappers cover release assets, repository archives, raw git
blobs, commit diffs/patches and raw repository contents. All of them stream
the body to disk instead of buffering it in memory.

Resume rules:

* `206 Partial Content` appends to the existing file.
* `200 OK` means the server ignored `Range`; the file is truncated and
  rewritten from byte 0.
* `416` with a file already equal to the remote size is treated as complete.
* Partial files are kept after a failure so a later call can resume.

`response->size` is the final file size. `response->resume_from`,
`response->bytes_written` and `response->aborted_by_user` describe the
transfer.

### Download to a sink

When the destination is not a file, use a write callback:

```c
typedef struct {
    char  *data;
    size_t len;
} buffer_t;

static int
on_chunk(void *userdata, const char *data, size_t len)
{
    buffer_t *buf = userdata;
    if (buffer_append(buf, data, len) != 0) {
        return -1; /* non-zero aborts the download */
    }
    return 0;
}

buffer_t buf = {0};
gh_client_sink_t sink = {
    .userdata = &buf,
    .write = on_chunk,
};

gh_client_download_opts_t dl = {
    .accept = "application/vnd.github.raw+json",
};
gh_client_response_t *res =
    gh_client_download_to_sink(client, url, &sink, &dl);
```

The callback receives decoded body bytes. Return `0` on success and non-zero
to abort. Resume and retries are disabled for sinks because an arbitrary
destination cannot be rewound.

V:

```v
fn on_chunk(userdata voidptr, data &char, len usize) int {
    return 0
}

sink := github.new_sink(on_chunk, unsafe { nil })
res := client.download_to_sink(url, &sink, &opts)
```

### Public web downloads

For public repositories, GitHub's web endpoints can be used without a token.
`gh_client_download_public()` accepts any `https://` URL and never sends
`Authorization`.

```c
gh_client_download_opts_t dl = {
    .dest_path = "/tmp/file.zip",
    .resume = 1,
};

gh_client_download_public(client,
    "https://raw.githubusercontent.com/owner/repo/main/README.md", &dl);

gh_client_repo_archive_download_web(client, "owner", "repo", "main",
    GH_ARCHIVE_REF_BRANCH, GH_ARCHIVE_ZIPBALL, &dl);

gh_client_repo_contents_download_web(client, "owner", "repo",
    "src/main.c", "main", &dl);

gh_client_repo_commit_diff_download_web(client, "owner", "repo",
    "<commit-sha>", &dl);

gh_client_repo_release_asset_download_web(client, "owner", "repo",
    "v1.0.0", "asset.zip", &dl);
```

Mappings:

| Function | Web URL |
|---|---|
| archive | `https://github.com/{owner}/{repo}/archive/refs/heads/{branch}.zip` / `refs/tags/{tag}.zip` / `{sha}.zip` |
| release asset | `https://github.com/{owner}/{repo}/releases/download/{tag}/{asset}` or `/releases/latest/download/{asset}` |
| contents | `https://raw.githubusercontent.com/{owner}/{repo}/{ref}/{path}` |
| commit diff/patch | `https://github.com/{owner}/{repo}/commit/{sha}.diff` / `.patch` |
| compare diff/patch | `https://github.com/{owner}/{repo}/compare/{base}...{head}.diff` / `.patch` |
| PR diff/patch | `https://github.com/{owner}/{repo}/pull/{n}.diff` / `.patch` |

Notes:
- Public repositories only; private repositories use the API functions with
  a token.
- `download_public` does not send credentials to any host.
- Web endpoints are not all documented; commit/PR diff and Atom feeds are
  unofficial. Rate limits are not guaranteed.

V:

```v
dl := github.new_download_opts('/tmp/file.zip', true)
res := client.repo_archive_download_web('owner', 'repo', 'main',
    github.archive_ref_branch, github.archive_zipball, &dl)
```

### Streaming uploads

```c
gh_client_upload_opts_t up = { .retry = { .max_attempts = 3 } };
gh_client_response_t *res = gh_client_repo_release_asset_upload_ex(
    client, upload_url, "asset.bin", NULL, "/tmp/asset.bin", &up);
```

* Files are read through a libcurl read callback; they are not loaded into
  memory.
* Retries rewind the file with a seek callback and start again from byte 0.
* GitHub does not support resumable release asset uploads.
* `422 already_exists` is not retried. A `502` may leave an empty asset in
  the `starter` state; delete it before retrying.
* `gh_client_repo_git_blob_create_from_file(client, owner, repo, path, &up)`
  streams a local file as base64 for the git blob endpoint. Its upload
  progress counts the encoded wire bytes (about 33% more than the file).

The library does not impose a size limit. GitHub's own limits still apply
(release assets under 2 GiB, git blobs/contents up to 100 MiB).

### Multiple accounts

```c
gh_client_t *alice = gh_client_new(&(gh_client_options_t){
    .token = alice_token, .timeout = 30,
});
gh_client_t *bob = gh_client_new(&(gh_client_options_t){
    .token = bob_token, .timeout = 30,
});

gh_client_response_t *r1 = gh_client_user_logged_in_get(alice);
gh_client_response_t *r2 = gh_client_user_logged_in_get(bob);
```

### Thread safety

* Use one client per thread. Never share a client between threads: it owns a
  libcurl easy handle, which is not safe to use concurrently.
* Different clients are independent and may be used from different threads.
* A response belongs to the caller and is released with
  `gh_client_response_free()`.

### Error Handling

Transport errors (DNS, TLS, timeout, ...) put the curl message into
`response->err_msg` and set `response->resp` to `NULL`.

HTTP errors (status >= 400) keep the error body in `response->resp` and
set `response->err_msg` to `HTTP <code>`.

For streaming downloads `response->resp` stays `NULL`; `response->size` is
the final file size and any failure is reported through `response->err_msg`.

```c
gh_client_response_t *res = gh_client_repo_release_by_tag(client, "briandowns", "spinner", "v1.29.16");
if (!gh_client_response_ok(res)) {
    fprintf(stderr, "%s\n", res->err_msg != NULL ? res->err_msg : "unknown error");
    gh_client_response_free(res);
}
```

### V bindings

`Response` exposes its state through methods instead of public fields:

```v
client := github.new_client(token, '')
defer { client.free() }

res := client.repo_releases_list('owner', 'repo', unsafe { nil })
if res.ok() {
    println(res.str())
}
println('status: ${res.code()}, size: ${res.body_size()}')
res.freeit()
```

Available methods: `ok()`, `is_err()`, `code()`, `body_size()`, `err()`,
`str()`, `resumed_from()`, `bytes_written()`, `aborted()`, `retry_after()`
and `freeit()`.

Proxy and progress:

```v
client.set_proxy('socks5h://127.0.0.1:1080')
client.set_no_proxy('localhost,127.0.0.1')

fn on_progress(p &github.Progress, userdata voidptr) int {
    println('${p.current}/${p.total}')
    return 0
}
client.set_progress_callback(on_progress, unsafe { nil })
```

To set proxy or other options at creation time:

```v
mut opts := github.default_client_options()
opts.token = &char(token.str)
opts.user_agent = &char('my-app'.str)
opts.proxy = &char('socks5h://127.0.0.1:1080'.str)
opts.timeout = 30
client := github.new_client_with_options(&opts)
```

Streaming download:

```v
res := client.repo_archive_download('owner', 'repo', 'main',
    github.archive_zipball, '/tmp/repo.zip', true)
if res.ok() {
    println('wrote ${res.body_size()} bytes, resumed from ${res.resumed_from()}')
}
res.freeit()
```

Generic entry point:

```v
mut dl := github.new_download_opts('/tmp/tree.json', true)
res := client.download_to_file(
    'https://api.github.com/repos/owner/repo/git/trees/main?recursive=1',
    &dl)
```

Convenience methods are `repo_release_asset_download`,
`repo_archive_download`, `repo_git_blob_download`,
`repo_commit_diff_download`, `repo_commit_patch_download` and
`repo_contents_download`.

Streaming upload:

```v
mut up := github.new_upload_opts(3)
res := client.repo_git_blob_create_from_file('owner', 'repo',
    '/tmp/big.bin', &up)
```

## Build shared object

To build the shared object:

```sh
make install
```

## Example 

Build the example:

```sh
make example
```

## API Coverage

* API response data is returned in a string containing JSON.
* The caller is responsible for how to handle the data.
* List calls support pagination.
* Each response from the API includes rate limit data.


### Repositories

- [x] List repositories
- [x] Retrieve a repository
- [x] Create repository
- [x] Create repository for authenticated user
- [x] Create repository from template
- [x] Update repository
- [x] Delete repository
- [x] List languages in repository

#### Branches

- [x] List branches
- [x] Get a branch
- [x] Rename a branch
- [x] Sync to an upstream
- [x] Merge a branch
- [x] Create a branch
- [x] Delete a branch
- [x] Create an orphan branch

#### Git Data

- [x] Create a blob
- [x] Get a blob
- [x] Create a tree
- [x] Get a tree
- [x] Create a commit
- [x] Get a commit
- [x] Create a reference
- [x] Get a reference
- [x] List matching references
- [x] Update a reference
- [x] Delete a reference
- [x] Create a tag
- [x] Get a tag

#### Commits

- [x] List commits
- [x] Get a commit
- [x] Compare commits
- [x] Get PR from commit

#### Pull Requests

- [x] List pull requests
- [x] Get a pull request by id
- [x] Create a pull request
- [x] Update a pull request
- [x] List pull request files
- [x] Check if pull request has been merged
- [x] Merge a pull request
- [ ] Update a pull request branch

#### Release

- [x] List releases
- [x] Create a release
- [x] Generate release notes
- [x] Get latest
- [x] Get by tag
- [x] Get by id
- [x] Update a release
- [x] Delete a release

##### Assets

- [x] List release assets
- [x] Get a release asset
- [x] Update a release asset
- [x] Delete a release asset
- [x] Upload a release asset

#### Stargazers

- [x] List stargazers

### Issues

- [x] List issues assigned to logged in user
- [x] List issues by repository
- [x] Create an issue
- [x] Get by id
- [x] Update an issue
- [x] Lock issue
- [x] Unlock issue

### Users

- [x] Get info for logged in user
- [x] Get info for user by id
- [x] Get hovercard info
- [x] List blocked users
- [x] Block a user
- [x] Unblock a user
- [x] List followers
- [x] Get rate limit info for auth'd user
- [x] List starred repositories
- [x] List user repositories

### Metrics

- [x] Community Profile Metrics
- [x] Repository Clones data
- [x] Top 10 referral paths
- [x] Top referral sources
- [x] Number of page views

### Activity

- [x] List events by organization
- [x] List events by user

### Billing

- [x] Get action billing by org

### Code of Conduct 

- [x] Get all codes of conduct
- [x] Get a code of conduct by key

## Requirements / Dependencies

* libcurl

## Contributing

Please feel free to open a PR!

## Contact

Brian Downs [@bdowns328](http://twitter.com/bdowns328)

## License

BSD 2 Clause [License](/LICENSE).
