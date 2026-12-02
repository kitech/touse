module flomo

import os
import json
import time
import crypto.md5
import vcp.curlv
import vcp.json as cjsonx
import touse.webapi

pub const default_base = 'https://flomoapp.com/api/v1'
pub const default_secret = 'dbbc3dd73364b4084c3a69346e0ce2b2'
pub const api_key = 'flomo_web'
pub const app_version = '4.0'
pub const platform = 'web'

@[heap]
pub struct Client {
pub mut:
    web         webapi.Client
    token       string
    secret      string = default_secret
    device_id   string = 'flomo-web'
    device_model string = 'web'
    tz          string = '8:0'
    upload_path string
}

pub fn new(token string) &Client {
    mut c := &Client{token: token}
    c.web = webapi.new()
    c.web.base = default_base
    c.web.bearer = token
    c.web.origin = 'https://v.flomoapp.com'
    c.web.referer = 'https://v.flomoapp.com/'
    c.web.extra['platform'] = 'Web'
    c.web.extra['device-id'] = c.device_id
    c.web.extra['device-model'] = c.device_model
    return c
}

fn (c &Client) u(path string) string {
    return c.web.base + '/' + path
}

fn (c &Client) base_params() map[string]string {
    return webapi.strmap(
        'timestamp', time.now().unix().str(),
        'api_key', api_key,
        'app_version', app_version,
        'platform', platform,
        'webp', '1',
    )
}

fn raw_sorted(params map[string]string) string {
    mut keys := params.keys()
    keys.sort()
    mut parts := []string{}
    for k in keys {
        v := params[k]
        if v == '' {
            continue
        }
        parts << '${k}=${v}'
    }
    return parts.join('&')
}

// file_ids 在签名中按 Python 端规则展开为 file_ids[]=<id>。
fn sign_parts(params map[string]string, file_ids []string, secret string) string {
    mut parts := []string{}
    for k, v in params {
        if v == '' {
            continue
        }
        parts << '${k}=${v}'
    }
    for id in file_ids {
        if id != '' {
            parts << 'file_ids[]=${id}'
        }
    }
    parts.sort()
    return md5.hexhash(parts.join('&') + secret)
}

pub fn sign(params map[string]string, secret string) string {
    return md5.hexhash(raw_sorted(params) + secret)
}

// 返回带签名的 query string（含前导 ?）。
fn (c &Client) signed_query(extra map[string]string) string {
    mut params := c.base_params()
    for k, v in extra {
        params[k] = v
    }
    sg := sign(params, c.secret)
    mut parts := []string{}
    for k, v in params {
        if v == '' {
            continue
        }
        parts << '${k}=${c.web.escape(v)}'
    }
    parts.sort()
    return '?' + parts.join('&') + '&sign=' + sg
}

fn (c &Client) signed_get(path string, extra map[string]string) !string {
    rsp := c.web.get(c.u(path) + c.signed_query(extra)) !
    return c.data(rsp.data)
}

fn (c &Client) signed_put_json(path string, data map[string]string, file_ids []string) !string {
    mut params := c.base_params()
    for k, v in data {
        params[k] = v
    }
    params['sign'] = sign_parts(params, file_ids, c.secret)
    mut body := json.encode(params)
    if file_ids.len > 0 {
        body = body[..body.len - 1] + ',"file_ids":' + json.encode(file_ids) + '}'
    }
    rsp := c.web.put(c.u(path), body) !
    return c.data(rsp.data)
}

fn (c &Client) signed_put(path string, data map[string]string) !string {
    return c.signed_put_json(path, data, []string{}) !
}

fn (c &Client) signed_post(path string, data map[string]string) !string {
    mut params := c.base_params()
    for k, v in data {
        params[k] = v
    }
    params['sign'] = sign(params, c.secret)
    rsp := c.web.post(c.u(path), json.encode(params)) !
    return c.data(rsp.data)
}

fn (c &Client) signed_delete(path string) !bool {
    rsp := c.web.del(c.u(path) + c.signed_query(map[string]string{})) !
    _ = c.data(rsp.data) !
    return rsp.stcode == 200
}

fn (c &Client) data(raw string) !string {
    j := cjsonx.parse(raw) !
    // 数字 code 用 sval 会取到空串，必须用 numval。
    if j.has('code') {
        code := webapi.numval(j, 'code')
        if code != 0 {
            return error('flomo code=${code}: ' + webapi.sval(j, 'message'))
        }
    }
    if !j.has('data') {
        return raw
    }
    return j.key('data').tostr()
}

// 登录返回 data.access_token（不再是原始响应）。
pub fn login(email string, password string) !string {
    mut c := new('')
    params := c.base_params()
    params['email'] = email
    params['password'] = password
    params['wechat_union_id'] = ''
    params['wechat_oa_open_id'] = ''
    params['sign'] = sign(params, c.secret)
    rsp := c.web.post(c.u('user/login_by_email'), json.encode(params)) !
    j := cjsonx.parse(rsp.data) !
    if j.has('code') {
        code := webapi.numval(j, 'code')
        if code != 0 {
            return error('flomo code=${code}: ' + webapi.sval(j, 'message'))
        }
    }
    d := if j.has('data') { j.key('data') } else { j }
    token := webapi.sval(d, 'access_token')
    if token == '' {
        token = webapi.sval(d, 'token')
    }
    if token == '' {
        return error('login failed: ' + rsp.data.subpfx(200))
    }
    return token
}

pub fn (c &Client) me() !string {
    return c.signed_get('user/me', map[string]string{}) !
}

pub fn (c &Client) latest(limit int) !string {
    return c.signed_get('memo/latest_updated_desc', webapi.strmap('limit', limit.str())) !
}

pub fn (c &Client) updated(limit int, latest_updated_at i64, latest_slug string) !string {
    return c.signed_get('memo/updated/', webapi.strmap(
        'limit', limit.str(),
        'latest_updated_at', latest_updated_at.str(),
        'latest_slug', latest_slug,
        'tz', c.tz,
    )) !
}

pub fn (c &Client) get_memo(slug string) !string {
    return c.signed_get('memo/${slug}', map[string]string{}) !
}

pub fn (c &Client) related(slug string) !string {
    return c.signed_get('memo/${slug}/recommended', webapi.strmap('type', '1')) !
}

pub fn (c &Client) tag_tree() !string {
    return c.signed_get('tag/tree', map[string]string{}) !
}

pub fn (c &Client) create_memo(content string, created_at string, file_ids []string) !string {
    mut data := webapi.strmap('content', content, 'source', 'web', 'tz', c.tz)
    if created_at != '' {
        data['created_at'] = created_at
    }
    return c.signed_put_json('memo', data, file_ids) !
}

pub fn (c &Client) update_memo(slug string, content string, pin int, file_ids []string) !string {
    mut data := webapi.strmap('content', content, 'source', 'web', 'tz', c.tz)
    if pin >= 0 {
        data['pin'] = pin.str()
    }
    return c.signed_put_json('memo/${slug}', data, file_ids) !
}

pub fn (c &Client) delete_memo(slug string) !bool {
    return c.signed_delete('memo/${slug}') !
}

pub fn (c &Client) rename_tag(old_tag string, new_tag string) !string {
    return c.signed_post('tag/rename', webapi.strmap('old_tag', old_tag, 'new_tag', new_tag)) !
}

pub fn (c &Client) upload(path string) !string {
    if c.upload_path == '' {
        return error('upload_path 未配置：flomo 图片上传端点未公开，需抓包后设置 Client.upload_path')
    }
    data := os.read_bytes(path) !
    rsp := c.web.post_multipart(c.u(c.upload_path) + c.signed_query(map[string]string{}), map[string]string{}, 'file', os.file_name(path), data, 'application/octet-stream') !
    return c.data(rsp.data)
}

pub fn (c &Client) download(url string, tofile string) !curlv.Result {
    return c.web.curl(url).get_tofile(tofile) !
}
