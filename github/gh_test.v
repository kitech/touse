import github
import os
import json

fn get_github_token() string {
    return os.getenv('GITHUB_TOKEN')
}

fn test_list_releases() {
    token := get_github_token()
    if token.len == 0 {
        println('GITHUB_TOKEN not set')
        return
    }
    
    client := github.new_client(token, '')
    
    // 只列出最新的release
    opts := unsafe { nil }
    res := client.repo_releases_list('kitech', 'aonix', opts)
    if isnil(res) {
        println('res is nil')
        client.free()
        return
    }
    
    json_str := github.strip_prefix(res.str())
    releases := json.decode([]github.Release, json_str) or { return }
    
    if releases.len > 0 {
        r := releases[0]
        println('Latest: ${r.tag_name} (id: ${r.id})')
        if r.assets.len > 0 {
            for asset in r.assets {
                println('  - ${asset.name} (id: ${asset.id}, size: ${asset.size})')
            }
        }
    }
    
    res.freeit()
    client.free()
}

fn test_2() {
    println('=== test_2 starting ===')
    token := get_github_token()
    if token.len == 0 {
        println('GITHUB_TOKEN not set')
        return
    }
    
    client := github.new_client(token, '')
    
    // v99 release id = 308035376 (不带模板参数)
    upload_url := 'https://uploads.github.com/repos/kitech/aonix/releases/308035376/assets'
    name := 'test_upload_v3.txt'
    label := 'Test-file'
    file_path := './README.md'
    
    res := client.repo_release_asset_upload(upload_url, name, label, file_path)
    if isnil(res) {
        println('upload res is nil')
        client.free()
        return
    }
    
    println('Upload resp_code: ${res.code()}')
    err := res.err()
    if err != '' {
        println('err_msg: ${err}')
    }
    if res.code() == 201 {
        println('upload success!')
    } else {
        println('upload failed')
    }
    
    res.freeit()
    client.free()
}
