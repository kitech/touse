module ydnote

import os
import time
import vcp.curlv
import vcp.json as cjsonx
import touse.webapi

pub const base = 'https://note.youdao.com'

@[heap]
pub struct Client {
pub mut:
    web  webapi.Client
    cstk string
}

pub fn new(cookie string, cstk string) &Client {
    mut c := &Client{cstk: cstk}
    c.web = webapi.new()
    c.web.base = base
    c.web.cookie = cookie
    c.web.origin = base
    c.web.referer = base + '/'
    return c
}

fn (c &Client) u(path string) string {
    sep := if path.contains('?') { '&' } else { '?' }
    return base + path + sep + 'cstk=' + c.cstk + '&keyfrom=web'
}

fn form_body(c &Client, fields map[string]string) string {
    mut parts := []string{}
    for k, v in fields {
        parts << '${k}=${c.web.escape(v)}'
    }
    return parts.join('&')
}

fn gen_file_id() string {
    return 'WEB' + time.now().unix_nano().str()
}

fn ok(rsp curlv.Result) ! {
    if rsp.stcode < 200 || rsp.stcode >= 300 {
        return error('HTTP ${rsp.stcode}: ${rsp.data.subpfx(200)}')
    }
}

pub struct FileInfo {
pub mut:
    id        string
    name      string
    parent_id string
    path      string
    is_dir    bool
    version   string
    content   string
}

fn conv(j &cjsonx.JSON) FileInfo {
    mut f := FileInfo{}
    f.id = webapi.sval(j, 'id')
    f.name = webapi.sval(j, 'name')
    f.parent_id = webapi.sval(j, 'parentId')
    f.path = webapi.sval(j, 'path')
    f.version = webapi.sval(j, 'version')
    f.content = webapi.sval(j, 'content')
    f.is_dir = webapi.sval(j, 'isDir') == 'true' || webapi.sval(j, 'isFolder') == 'true'
    return f
}

fn files_from(j &cjsonx.JSON) []FileInfo {
    mut arr := j
    if j.has('fileList') {
        arr = j.key('fileList')
    }
    mut out := []FileInfo{}
    if !arr.isArray() {
        return out
    }
    for i := 0; i < arr.size(); i++ {
        out << conv(arr.index(i))
    }
    return out
}

// GET /yws/api/self?method=get —— 当前登录用户信息（原始 JSON）。
pub fn (c &Client) self() !string {
    rsp := c.web.get(c.u('/yws/api/self?method=get')) !
    ok(rsp)!
    return rsp.data
}

// POST /yws/api/personal/file?method=listEntireByParentPath —— 根目录全部条目。
pub fn (c &Client) root() ![]FileInfo {
    rsp := c.web.post(c.u('/yws/api/personal/file?method=listEntireByParentPath&path=/'), '') !
    return files_from(c.web.json(rsp) !)
}

pub fn (c &Client) list_dir(dir_id string, len int, start int) ![]FileInfo {
    u := c.u('/yws/api/personal/file/${dir_id}?method=listPageByParentId&all=true&f=true&len=${len}&start=${start}&sort=1&isReverse=false')
    rsp := c.web.post(u, '') !
    return files_from(c.web.json(rsp) !)
}

pub fn (c &Client) get_file(file_id string) !FileInfo {
    rsp := c.web.get(c.u('/yws/api/personal/file/${file_id}?method=getById')) !
    return conv(c.web.json(rsp) !)
}

// 建目录/笔记统一走 sync?method=push 表单（服务端按 fileId 区分新建与更新）。
pub fn (c &Client) create_dir(parent_id string, name string) !FileInfo {
    ts := time.now().unix().str()
    fid := gen_file_id()
    fields := webapi.strmap(
        'fileId', fid,
        'name', name,
        'domain', '1',
        'parentId', parent_id,
        'rootVersion', '-1',
        'sessionId', '',
        'dir', 'true',
        'createTime', ts,
        'modifyTime', ts,
        'editorVersion', '1602642730000',
    )
    rsp := c.web.post_form(c.u('/yws/api/personal/sync?method=push'), form_body(c, fields)) !
    ok(rsp)!
    return FileInfo{id: fid, name: name, parent_id: parent_id, is_dir: true}
}

pub fn (c &Client) create_note(parent_id string, name string, content string) !FileInfo {
    ts := time.now().unix().str()
    fid := gen_file_id()
    fields := webapi.strmap(
        'fileId', fid,
        'name', name,
        'domain', '1',
        'parentId', parent_id,
        'rootVersion', '-1',
        'sessionId', '',
        'dir', 'false',
        'createTime', ts,
        'modifyTime', ts,
        'editorVersion', '1602642730000',
        'bodyString', content,
        'transactionTime', ts,
        'transactionId', fid,
    )
    rsp := c.web.post_form(c.u('/yws/api/personal/sync?method=push'), form_body(c, fields)) !
    ok(rsp)!
    return FileInfo{id: fid, name: name, parent_id: parent_id, content: content}
}

pub fn (c &Client) save_note(file_id string, name string, content string) !FileInfo {
    ts := time.now().unix().str()
    fields := webapi.strmap(
        'fileId', file_id,
        'name', name,
        'domain', '1',
        'parentId', '',
        'rootVersion', '-1',
        'sessionId', '',
        'dir', 'false',
        'modifyTime', ts,
        'editorVersion', '1602642730000',
        'bodyString', content,
        'transactionTime', ts,
        'transactionId', file_id,
    )
    rsp := c.web.post_form(c.u('/yws/api/personal/sync?method=push'), form_body(c, fields)) !
    ok(rsp)!
    return FileInfo{id: file_id, name: name, content: content}
}

pub fn (c &Client) delete(file_id string) !bool {
    fields := webapi.strmap(
        'method', 'delete',
        'fileId', file_id,
        'rootVersion', '-1',
        'sessionId', '',
        'modifyTime', time.now().unix().str(),
        'keyfrom', 'web',
    )
    rsp := c.web.post_form(c.u('/yws/mapi/personal/sync'), form_body(c, fields)) !
    ok(rsp)!
    return true
}

// POST sync?method=download —— 按 fileId 取文件/图片原始字节。
pub fn (c &Client) download_file(file_id string) ![]u8 {
    fields := webapi.strmap('fileId', file_id, 'version', '-1', 'read', 'true')
    rsp := c.web.post_form(c.u('/yws/api/personal/sync?method=download'), form_body(c, fields)) !
    ok(rsp)!
    return rsp.data.bytes()
}

pub fn (c &Client) upload_image(path string) !string {
    data := os.read_bytes(path) !
    u1 := c.u('/yws/api/personal/sync/upload')
    rsp1 := c.web.post_headers(u1, '', webapi.strmap('File-Size', data.len.str())) !
    j1 := c.web.json(rsp1) !
    tid := webapi.sval(j1, 'transmitId')
    if tid == '' {
        return error('no transmitId')
    }
    u2 := base + '/yws/api/personal/sync/upload/${tid}'
    rsp2 := c.web.post_bytes(u2, data, 'application/octet-stream') !
    ok(rsp2)!

    ts := time.now().unix().str()
    rid := 'WEBRESOURCE' + gen_file_id()
    name := os.file_name(path)
    u3 := c.u('/yws/api/personal/sync?method=putResource&resourceId=${rid}&resourceName=${c.web.escape(name)}&rootVersion=-1&sessionId=&transmitId=${tid}&genIcon=true&createTime=${ts}&modifyTime=${ts}')
    rsp3 := c.web.post(u3, '') !
    ok(rsp3)!
    // 服务端在响应头 url 中返回可直接引用的图片地址。
    url := webapi.header_value(rsp3, 'url')
    if url != '' {
        return url
    }
    return rid
}

pub fn resource_url(resource_id string) string {
    n := if resource_id.len > 0 { resource_id[0..1] } else { '0' }
    return base + '/yws/res/${n}/${resource_id}'
}

pub fn (c &Client) download(url string, tofile string) !bool {
    rsp := curlv.new().url(url).cookie(c.web.cookie).get_tofile(tofile) !
    return rsp.stcode == 200
}
