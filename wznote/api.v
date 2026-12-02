module wznote

import os
import json
import vcp.curlv
import vcp.json as cjsonx
import touse.webapi

pub const default_server = 'https://note.wiz.cn'
pub const AS_URL = 'https://as.wiz.cn'

@[heap]
pub struct Client {
pub mut:
    web          webapi.Client
    token        string
    kb_server    string
    kb_guid      string
    upload_field string = 'data'
}

pub fn new() &Client {
    mut c := &Client{}
    c.web = webapi.new()
    c.web.base = default_server
    return c
}

pub fn new_with_token(token string, kb_server string, kb_guid string) &Client {
    mut c := new()
    c.token = token
    c.kb_server = kb_server
    c.kb_guid = kb_guid
    if kb_server != '' {
        c.web.base = kb_server
    }
    c.web.extra['X-Wiz-Token'] = token
    c.web.referer = c.web.base + '/'
    c.web.origin = c.web.base
    return c
}

pub fn login(user_id string, password string) !&Client {
    mut c := new()
    body := webapi.jobj('userId', user_id, 'password', password)
    rsp := c.web.post(AS_URL + '/as/user/login', body) !
    j := c.json(rsp) !
    d := result(j)
    token := webapi.sval(d, 'token')
    if token == '' {
        return error('login failed: ' + rsp.data.subpfx(200))
    }
    return new_with_token(token, webapi.sval(d, 'kbServer'), webapi.sval(d, 'kbGuid'))
}

fn (c &Client) u(path string) string {
    return c.web.base + path.replace('{kbGuid}', c.kb_guid)
}

fn check(j &cjsonx.JSON) ! {
    if !j.has('returnCode') {
        return
    }
    rc := webapi.numval(j, 'returnCode')
    if rc != 200 {
        return error('wznote returnCode=${rc}: ${webapi.sval(j, 'returnMessage')}')
    }
}

fn (c &Client) json(rsp curlv.Result) !&cjsonx.JSON {
    j := c.web.json(rsp) !
    check(j) !
    return j
}

fn result(j &cjsonx.JSON) &cjsonx.JSON {
    return if j.has('result') { j.key('result') } else { j }
}

pub struct NoteInfo {
pub mut:
    guid     string
    title    string
    category string
    html     string
    version  string
    data     string
}

fn conv(j &cjsonx.JSON) NoteInfo {
    mut n := NoteInfo{}
    n.guid = webapi.sval(j, 'docGuid')
    if n.guid == '' {
        n.guid = webapi.sval(j, 'guid')
    }
    n.title = webapi.sval(j, 'title')
    n.category = webapi.sval(j, 'category')
    n.html = webapi.sval(j, 'html')
    n.version = webapi.sval(j, 'version')
    n.data = j.tostr()
    return n
}

fn notes_from(j &cjsonx.JSON) []NoteInfo {
    arr := result(j)
    mut out := []NoteInfo{}
    if !arr.isArray() {
        return out
    }
    for i := 0; i < arr.size(); i++ {
        out << conv(arr.index(i))
    }
    return out
}

pub fn (c &Client) list_categories() ![]string {
    rsp := c.web.get(c.u('/ks/category/all/{kbGuid}')) !
    j := result(c.json(rsp) !)
    mut out := []string{}
    if !j.isArray() {
        return out
    }
    for i := 0; i < j.size(); i++ {
        item := j.index(i)
        name := if item.isString() { item.tostr() } else { webapi.sval(item, 'name') }
        if name != '' {
            out << name
        }
    }
    return out
}

pub fn (c &Client) create_category(parent string, child string) !bool {
    rsp := c.web.post(c.u('/ks/category/create/{kbGuid}'), webapi.jobj('parent', parent, 'child', child)) !
    _ = c.json(rsp) !
    return true
}

pub fn (c &Client) list_notes(category string, start int, count int) ![]NoteInfo {
    mut u := c.u('/ks/note/list/category/{kbGuid}')
    mut qs := []string{}
    if category != '' {
        qs << 'category=' + c.web.escape(category)
    }
    if start > 0 {
        qs << 'start=${start}'
    }
    if count > 0 {
        qs << 'count=${count}'
    }
    qs << 'orderBy=created'
    u += '?' + qs.join('&')
    rsp := c.web.get(u) !
    return notes_from(c.json(rsp) !)
}

pub fn (c &Client) list_notes_by_tag(tag string, start int, count int) ![]NoteInfo {
    mut u := c.u('/ks/note/list/tag/{kbGuid}?tag=' + c.web.escape(tag))
    if start > 0 {
        u += '&start=${start}'
    }
    if count > 0 {
        u += '&count=${count}'
    }
    rsp := c.web.get(u) !
    return notes_from(c.json(rsp) !)
}

pub fn (c &Client) download_note(doc_guid string) !NoteInfo {
    u := c.u('/ks/note/download/{kbGuid}/${doc_guid}?downloadInfo=1&downloadData=1')
    rsp := c.web.get(u) !
    j := c.json(rsp) !
    mut n := conv(result(j))
    n.data = j.tostr()
    return n
}

pub fn (c &Client) note_info(doc_guid string) !string {
    rsp := c.web.get(c.u('/ks/note/info/{kbGuid}/${doc_guid}')) !
    return rsp.data
}

pub fn (c &Client) note_view(doc_guid string) !string {
    rsp := c.web.get(c.u('/ks/note/view/{kbGuid}/${doc_guid}/')) !
    return rsp.data
}

pub fn (c &Client) note_resource(doc_guid string, res_name string) !string {
    rsp := c.web.get(c.u('/ks/note/view/{kbGuid}/${doc_guid}/index_files/${c.web.escape(res_name)}')) !
    return rsp.data
}

pub fn (c &Client) note_abstract(doc_guid string) !string {
    rsp := c.web.get(c.u('/ks/note/abstract/{kbGuid}/${doc_guid}')) !
    return rsp.data
}

pub fn (c &Client) history_list(doc_guid string, obj_type string, obj_guid string) !string {
    mut u := c.u('/ks/history/list/{kbGuid}/${doc_guid}?objType=' + c.web.escape(obj_type))
    if obj_guid != '' {
        u += '&objGuid=' + c.web.escape(obj_guid)
    }
    rsp := c.web.get(u) !
    return rsp.data
}

// obj_type 取 document / attachment / resource；obj_id 为附件或资源标识。
pub fn (c &Client) download_object(doc_guid string, obj_id string, obj_type string) !curlv.Result {
    mut u := c.u('/ks/object/download/{kbGuid}/${doc_guid}?objType=' + c.web.escape(obj_type))
    if obj_id != '' {
        u += '&objId=' + c.web.escape(obj_id)
    }
    return c.web.get(u) !
}

pub fn (c &Client) create_note(title string, html string, category string) !string {
    body := '{"kbGuid":' + json.encode(c.kb_guid) + ',"title":' + json.encode(title) + ',"html":' + json.encode(html) + ',"category":' + json.encode(category) + '}'
    rsp := c.web.post(c.u('/ks/note/create/{kbGuid}'), body) !
    d := result(c.json(rsp) !)
    guid := webapi.sval(d, 'docGuid')
    if guid == '' {
        guid = webapi.sval(d, 'guid')
    }
    return guid
}

pub fn (c &Client) save_note(doc_guid string, html string, resources []string) !bool {
    body := '{"kbGuid":' + json.encode(c.kb_guid) + ',"docGuid":' + json.encode(doc_guid) + ',"html":' + json.encode(html) + ',"resources":' + json.encode(resources) + '}'
    rsp := c.web.put(c.u('/ks/note/save/{kbGuid}/${doc_guid}'), body) !
    _ = c.json(rsp) !
    return true
}

pub fn (c &Client) delete_note(doc_guid string) !bool {
    rsp := c.web.del(c.u('/ks/note/delete/{kbGuid}/${doc_guid}/')) !
    _ = c.json(rsp) !
    return true
}

pub fn (c &Client) upload_resource(doc_guid string, path string) !string {
    data := os.read_bytes(path) !
    fields := webapi.strmap('kbGuid', c.kb_guid, 'docGuid', doc_guid)
    rsp := c.web.post_multipart(c.u('/ks/resource/upload/{kbGuid}/${doc_guid}'), fields, c.upload_field, os.file_name(path), data, 'application/octet-stream') !
    d := result(c.json(rsp) !)
    return webapi.sval(d, 'resourceGuid')
}

pub fn (c &Client) attachments(doc_guid string) !string {
    rsp := c.web.get(c.u('/ks/note/attachments/{kbGuid}/${doc_guid}')) !
    return rsp.data
}

pub fn (c &Client) download(url string, tofile string) !curlv.Result {
    return c.web.curl(url).get_tofile(tofile) !
}
