module wolai

import os
import json
import time
import vcp.curlv
import vcp.json as cjsonx
import touse.webapi

pub const default_base = 'https://api.wolai.com'

@[heap]
pub struct Client {
pub mut:
    web          webapi.Client
    create_path  string
    update_path  string
}

pub fn new(cookie string) &Client {
    mut c := &Client{}
    c.web = webapi.new()
    c.web.base = default_base
    c.web.cookie = cookie
    c.web.origin = 'https://www.wolai.com'
    c.web.referer = 'https://www.wolai.com/'
    c.web.extra['host'] = host_of(default_base)
    c.web.extra['Sec-Fetch-Dest'] = 'empty'
    c.web.extra['Sec-Fetch-Mode'] = 'cors'
    c.web.extra['Sec-Fetch-Site'] = 'same-site'
    c.web.extra['wolai-os-platform'] = 'mac'
    c.web.extra['wolai-client-platform'] = 'web'
    c.web.extra['wolai-app-version'] = '1.2.2-4'
    c.web.extra['wolai-client-version'] = ''
    c.web.extra['reqId'] = time.now().unix_nano().str()
    c.web.extra['x-client-timezone'] = 'Asia/Shanghai'
    c.web.extra['x-client-timeoffset'] = '-480'
    return c
}

pub fn new_with_base(cookie string, base string) &Client {
    mut c := new(cookie)
    c.web.base = base
    c.web.extra['host'] = host_of(base)
    return c
}

fn host_of(base string) string {
    s := base.replace('https://', '').replace('http://', '')
    return s.split('/')[0]
}

fn (c &Client) u(path string) string {
    return c.web.base + '/v1/' + path
}

fn (c &Client) post(path string, body string) !string {
    rsp := c.web.post(c.u(path), body) !
    _ = c.check(rsp.data) !
    return rsp.data
}

fn (c &Client) check(raw string) !&cjsonx.JSON {
    j := cjsonx.parse(raw) !
    // code 是数字节点，sval 取到的是空串，必须用 numval。
    if j.has('code') {
        code := webapi.numval(j, 'code')
        if code != 1000 && code != 0 {
            return error('wolai code=${code}: ' + webapi.sval(j, 'message'))
        }
    }
    return j
}

pub fn (c &Client) me() !string {
    return c.post('authentication/user/getUserInfo', '') !
}

pub fn (c &Client) teams() !string {
    return c.post('workspace/getTeams', '') !
}

pub fn (c &Client) workspaces(space_id string) !string {
    return c.post('workspace/getWorkspace', webapi.jobj('spaceId', space_id)) !
}

pub fn (c &Client) workspace_pages(space_id string) !string {
    return c.post('workspace/getWorkspacePages', webapi.jobj('spaceId', space_id)) !
}

fn export_body(page_id string, page_title string, include_sub_page bool) string {
    return '{"pageId":' + json.encode(page_id) + ',"pageTitle":' + json.encode(page_title) + ',"options":{"recoverTree":true,"generateToc":"all","includeSubPage":' + include_sub_page.str() + '}}'
}

fn export_url(c &Client, path string, body string) !string {
    raw := c.post(path, body) !
    j := cjsonx.parse(raw) !
    d := if j.has('data') { j.key('data') } else { j }
    u := webapi.sval(d, 'url')
    if u == '' {
        u = webapi.sval(d, 'downloadUrl')
    }
    if u == '' && d.isString() {
        u = d.tostr()
    }
    return u
}

// 导出为异步任务：返回的 downloadUrl 需在服务端生成后再下载。
pub fn (c &Client) export_markdown(page_id string, page_title string, include_sub_page bool) !string {
    return export_url(c, 'exportMarkdown', export_body(page_id, page_title, include_sub_page)) !
}

pub fn (c &Client) export_html(page_id string, page_title string, include_sub_page bool) !string {
    return export_url(c, 'exportHtml', export_body(page_id, page_title, include_sub_page)) !
}

pub fn (c &Client) signed_display_url(filename string, bucket string, block_id string) !string {
    fields := webapi.strmap('filename', filename, 'bucket', bucket, 'blockId', block_id)
    rsp := c.web.post_multipart_fields(c.u('file/getSignedDisplayUrl'), fields) !
    j := c.check(rsp.data) !
    d := if j.has('data') { j.key('data') } else { j }
    u := webapi.sval(d, 'url')
    if u == '' {
        u = webapi.sval(d, 'displayUrl')
    }
    if u == '' {
        u = webapi.sval(d, 'signedUrl')
    }
    return u
}

pub fn (c &Client) create_page(body string) !curlv.Result {
    if c.create_path == '' {
        return error('create_path 未配置：写页面端点未公开，需抓包后设置 Client.create_path')
    }
    return c.web.post(c.u(c.create_path), body) !
}

pub fn (c &Client) update_page(body string) !curlv.Result {
    if c.update_path == '' {
        return error('update_path 未配置：写页面端点未公开，需抓包后设置 Client.update_path')
    }
    return c.web.post(c.u(c.update_path), body) !
}

pub fn (c &Client) download(url string, tofile string) !curlv.Result {
    return c.web.curl(url).get_tofile(tofile) !
}

pub fn page_from(j &cjsonx.JSON) string {
    for k in ['id', 'pageId', 'blockId'] {
        s := webapi.sval(j, k)
        if s != '' {
            return s
        }
    }
    return ''
}

pub fn upload_body(path string) string {
    return webapi.jobj('filename', os.file_name(path))
}
