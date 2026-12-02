module shimo

import os
import vcp.curlv
import vcp.json as cjsonx
import touse.webapi

pub const default_base = 'https://shimo.im'
pub const default_api_key = 'Vxur4cvbn7Y4ZRQkyb75dzKQdBFsVw809zooy5HW+ng'

@[heap]
pub struct Client {
pub mut:
    web        webapi.Client
    token      string
    api_key    string = default_api_key
    save_path  string
    upload_path string
}

pub fn new(token string) &Client {
    mut c := &Client{token: token}
    c.web = webapi.new()
    c.web.base = default_base
    c.web.bearer = token
    c.web.origin = default_base
    c.web.referer = default_base + '/'
    c.web.extra['x-shimo-api-key'] = c.api_key
    return c
}

pub fn new_with_base(token string, base string) &Client {
    mut c := new(token)
    c.web.base = base
    c.web.origin = base
    c.web.referer = base + '/'
    return c
}

pub fn (c &Client) set_api_key(key string) {
    c.api_key = key
    c.web.extra['x-shimo-api-key'] = key
}

fn (c &Client) u(path string) string {
    return c.web.base + path
}

// /api/sas/* 使用裸 token 而非 Bearer（见 rush-shimo-cli 的 auth: 'raw'）。
fn (c &Client) sas_web() webapi.Client {
    mut w := c.web
    w.bearer = ''
    w.raw_auth = c.token
    return w
}

pub fn (c &Client) me() !string {
    rsp := c.web.get(c.u('/lizard-api/users/me')) !
    return rsp.data
}

pub fn (c &Client) list_files(folder string) !string {
    mut u := c.u('/lizard-api/files')
    if folder != '' {
        u += '?folder=' + c.web.escape(folder)
    }
    rsp := c.web.get(u) !
    return rsp.data
}

pub fn (c &Client) recent_files() !string {
    rsp := c.web.get(c.u('/lizard-api/files/recent')) !
    return rsp.data
}

pub fn (c &Client) get_file(file_id string) !string {
    rsp := c.web.get(c.u('/lizard-api/files/${file_id}')) !
    return rsp.data
}

pub fn (c &Client) plain_text(file_id string) !string {
    rsp := c.web.get(c.u('/sdk/v2/collab-files/${file_id}/plain-text')) !
    j := c.web.json(rsp) !
    for k in ['text', 'content', 'plain_text'] {
        s := webapi.sval(j, k)
        if s != '' {
            return s
        }
    }
    return rsp.data
}

pub fn (c &Client) sheet_content(file_id string) !string {
    rsp := c.web.get(c.u('/lizard-api/files/${file_id}/content')) !
    return rsp.data
}

pub fn (c &Client) sheet_values(file_id string, range string) !string {
    mut u := c.u('/api/sas/files/${file_id}/sheets/values')
    if range != '' {
        u += '?range=' + c.web.escape(range)
    }
    rsp := c.sas_web().get(u) !
    return rsp.data
}

pub fn (c &Client) doc_sidebar_info(file_id string, page_size int) !string {
    sz := if page_size > 0 { page_size } else { 20 }
    rsp := c.web.get(c.u('/sdk/v2/collab-files/${file_id}/doc-sidebar-info?pageSize=${sz}')) !
    return rsp.data
}

pub fn (c &Client) mention_at_list(file_id string) !string {
    rsp := c.web.get(c.u('/sdk/v2/collab-files/${file_id}/mention-at-list')) !
    return rsp.data
}

pub fn (c &Client) comment_count(file_id string) !i64 {
    rsp := c.web.get(c.u('/sdk/v2/collab-files/${file_id}/comment-count')) !
    j := c.web.json(rsp) !
    return webapi.ival(j, 'count')
}

pub fn (c &Client) save(body string) !curlv.Result {
    if c.save_path == '' {
        return error('save_path 未配置：个人版写接口未公开，需抓包后设置 Client.save_path')
    }
    return c.web.post(c.u(c.save_path), body) !
}

pub fn (c &Client) upload(path string) !curlv.Result {
    if c.upload_path == '' {
        return error('upload_path 未配置：个人版传图接口未公开，需抓包后设置 Client.upload_path')
    }
    data := os.read_bytes(path) !
    return c.web.post_bytes(c.u(c.upload_path), data, 'application/octet-stream') !
}

pub fn (c &Client) upload_json(path string, body string) !curlv.Result {
    if c.upload_path == '' {
        return error('upload_path 未配置：个人版传图接口未公开，需抓包后设置 Client.upload_path')
    }
    return c.web.post(c.u(c.upload_path), body) !
}

pub fn file_id(j &cjsonx.JSON) string {
    for k in ['id', 'fileId', 'guid'] {
        s := webapi.sval(j, k)
        if s != '' {
            return s
        }
    }
    return ''
}

pub fn body_with_text(text string) string {
    return webapi.jobj('content', text)
}
