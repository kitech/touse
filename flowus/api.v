module flowus

import os
import json
import vcp.curlv
import vcp.json as cjsonx
import touse.webapi

pub const default_base = 'https://api.flowus.cn'

@[heap]
pub struct Client {
pub mut:
    web webapi.Client
}

pub fn new(token string) &Client {
    mut c := &Client{}
    c.web = webapi.new()
    c.web.base = default_base
    c.web.bearer = token
    c.web.origin = 'https://www.flowus.cn'
    c.web.referer = 'https://www.flowus.cn/'
    return c
}

pub fn new_with_base(token string, base string) &Client {
    mut c := new(token)
    c.web.base = base
    return c
}

fn (c &Client) u(path string) string {
    return c.web.base + '/v2' + path
}

pub struct PageInfo {
pub mut:
    id    string
    title string
    data  string
}

fn conv(j &cjsonx.JSON) PageInfo {
    mut p := PageInfo{}
    p.id = webapi.sval(j, 'id')
    p.title = webapi.sval(j, 'title')
    p.data = j.tostr()
    return p
}

// V2 的 title/children 均为块结构，不支持裸字符串。
fn rich_text(s string) string {
    enc := json.encode(s)
    return '[{"type":"text","text":{"content":${enc},"link":null},"plain_text":${enc},"href":null}]'
}

fn paragraph_block(s string) string {
    return '{"object":"block","type":"paragraph","paragraph":{"rich_text":' + rich_text(s) + '}}'
}

fn blocks(children []string) []string {
    mut out := []string{}
    for s in children {
        out << paragraph_block(s)
    }
    return out
}

fn parent_obj(page_id string) string {
    if page_id == '' {
        return ''
    }
    return '"parent":{"type":"page_id","page_id":' + json.encode(page_id) + '}'
}

pub fn (c &Client) me() !PageInfo {
    rsp := c.web.get(c.u('/users/me')) !
    return conv(c.web.json(rsp) !)
}

pub fn (c &Client) search(query string) !string {
    body := webapi.jobj('query', query)
    rsp := c.web.post(c.u('/search'), body) !
    return rsp.data
}

pub fn (c &Client) get_page(page_id string) !PageInfo {
    rsp := c.web.get(c.u('/pages/${page_id}')) !
    return conv(c.web.json(rsp) !)
}

pub fn (c &Client) block_children(block_id string, cursor string, page_size int) !string {
    mut u := c.u('/blocks/${block_id}/children')
    if cursor != '' {
        u += '?start_cursor=' + c.web.escape(cursor)
    }
    if page_size > 0 {
        u += if u.contains('?') { '&page_size=' } else { '?page_size=' } + page_size.str()
    }
    rsp := c.web.get(u) !
    return rsp.data
}

pub fn (c &Client) page_markdown(page_id string) !string {
    rsp := c.web.get(c.u('/pages/${page_id}/content/markdown')) !
    return rsp.data
}

pub fn (c &Client) create_page(parent_id string, title string, children []string) !PageInfo {
    mut parts := []string{}
    p := parent_obj(parent_id)
    if p != '' {
        parts << p
    }
    parts << '"title":' + rich_text(title)
    bs := blocks(children)
    if bs.len > 0 {
        parts << '"children":[' + bs.join(',') + ']'
    }
    rsp := c.web.post(c.u('/pages'), '{' + parts.join(',') + '}') !
    return conv(c.web.json(rsp) !)
}

// markdown 与 children 互斥，无法一次同时提交；本函数使用 markdown 字段。
pub fn (c &Client) create_page_markdown(parent_id string, title string, markdown string) !PageInfo {
    mut parts := []string{}
    p := parent_obj(parent_id)
    if p != '' {
        parts << p
    }
    parts << '"title":' + rich_text(title)
    parts << '"markdown":' + json.encode(markdown)
    rsp := c.web.post(c.u('/pages'), '{' + parts.join(',') + '}') !
    return conv(c.web.json(rsp) !)
}

pub fn (c &Client) append_blocks(block_id string, children []string) !string {
    bs := blocks(children)
    rsp := c.web.post(c.u('/blocks/${block_id}/children'), '{"children":[' + bs.join(',') + ']}') !
    return rsp.data
}

pub struct UploadTicket {
pub mut:
    upload_url     string
    oss_name       string
    file_url       string
    content_length i64
    size           i64
    parent         string
    method         string
    headers        map[string]string
}

// POST /v2/files/upload-url —— 取预签名上传目标；filename/content_type/
// content_length/parent 均为必填，content_length 最大 100MB。
pub fn (c &Client) upload_url(filename string, content_type string, content_length int, page_id string) !UploadTicket {
    body := '{"filename":' + json.encode(filename) + ',"content_type":' + json.encode(content_type) + ',"content_length":' + content_length.str() + ',"parent":{"type":"page_id","page_id":' + json.encode(page_id) + '}}'
    rsp := c.web.post(c.u('/files/upload-url'), body) !
    j := c.web.json(rsp) !
    mut t := UploadTicket{headers: map[string]string{}}
    t.upload_url = webapi.sval(j, 'upload_url')
    if t.upload_url == '' {
        t.upload_url = webapi.sval(j, 'url')
    }
    t.oss_name = webapi.sval(j, 'oss_name')
    t.file_url = webapi.sval(j, 'file_url')
    t.content_length = webapi.numval(j, 'content_length')
    t.size = webapi.numval(j, 'size')
    if t.size == 0 {
        t.size = t.content_length
    }
    t.parent = page_id
    t.method = webapi.sval(j, 'method')
    if t.method == '' {
        t.method = 'PUT'
    }
    if j.has('headers') {
        t.headers = json.decode(map[string]string, j.key('headers').json_str()) or { map[string]string{} }
    }
    if t.upload_url == '' {
        return error('no upload_url in response')
    }
    return t
}

fn ctype_for(path string) string {
    if path.ends_with('.png') {
        return 'image/png'
    } else if path.ends_with('.jpg') || path.ends_with('.jpeg') {
        return 'image/jpeg'
    } else if path.ends_with('.gif') {
        return 'image/gif'
    } else if path.ends_with('.webp') {
        return 'image/webp'
    }
    return 'application/octet-stream'
}

// 预签名地址在 COS 等外部存储上，不能带本站 Bearer；
// 只需原样回传 upload_url 响应中的 headers（含 x-cos-callback）。
pub fn (c &Client) upload(t UploadTicket, path string) !curlv.Result {
    data := os.read_bytes(path) !
    ctype := t.headers['Content-Type']
    if ctype == '' {
        ctype = ctype_for(path)
    }
    mut w := webapi.new()
    w.referer = 'https://www.flowus.cn/'
    return w.put_bytes_with(t.upload_url, data, ctype, t.headers) !
}
