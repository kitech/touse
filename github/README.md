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
`str()` and `freeit()`.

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
