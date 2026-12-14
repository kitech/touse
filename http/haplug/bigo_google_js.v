module haplug

import vcp.json
import touse.htmpar
import touse.qjs

// BigoGoogleJsResult is the browser state produced by Google's inline
// SearchGuard/BotGuard challenge.
struct BigoGoogleJsResult {
	ok       bool
	sg_ss    string
	redirect string
	err      string
}

pub struct BigoGoogleJsCapture {
pub:
	cookie   string
	redirect string
	beacons  []string
}

const bigo_google_js_prelude = '
var window = globalThis;
window.window = window;
window.self = window;
window.top = window;
window.parent = window;
window.name = "";
window.isSecureContext = true;
window.__cookie = "";
window.__redirect = "";
window.__beacons = [];
window.__timers = [];
window.__now0 = Date.now();
window.console = { log:function(){}, error:function(){}, warn:function(){}, info:function(){} };
window.setTimeout = function(fn, ms){ if (typeof fn === "function") window.__timers.push(fn); return window.__timers.length; };
window.clearTimeout = function(id){};
window.setInterval = function(fn, ms){ return 0; };
window.clearInterval = function(id){};
window.setImmediate = function(fn){ if (typeof fn === "function") window.__timers.push(fn); return window.__timers.length; };
window.requestIdleCallback = function(fn){ if (typeof fn === "function") window.__timers.push(fn); return window.__timers.length; };
window.cancelIdleCallback = function(id){};
window.requestAnimationFrame = function(fn){ if (typeof fn === "function") window.__timers.push(fn); return 1; };
window.cancelAnimationFrame = function(id){};
window.__runTimers = function(){ var t = window.__timers; window.__timers = []; for (var i=0; i<t.length; i++){ try{ t[i](); }catch(e){} } };
var __fakeNode = function(){ return { style:{}, setAttribute:function(){}, appendChild:function(){}, removeChild:function(){}, addEventListener:function(){}, removeEventListener:function(){}, focus:function(){}, click:function(){}, innerHTML:"", textContent:"" }; };
window.document = {
  get cookie(){ return window.__cookie; },
  set cookie(v){ window.__cookie = String(v); },
  getElementById:function(id){ return __fakeNode(); },
  querySelector:function(s){ return __fakeNode(); },
  querySelectorAll:function(s){ return []; },
  getElementsByTagName:function(s){ return []; },
  createElement:function(s){ return __fakeNode(); },
  createTextNode:function(s){ return __fakeNode(); },
  addEventListener:function(){},
  removeEventListener:function(){},
  body:__fakeNode(),
  head:__fakeNode(),
  documentElement:__fakeNode(),
  hidden:false,
  visibilityState:"visible",
  readyState:"complete"
};
window.location = {
  href:"__PAGE_URL__",
  search:"__PAGE_SEARCH__",
  hash:"",
  replace:function(u){ window.__redirect = String(u); },
  assign:function(u){ window.__redirect = String(u); },
  reload:function(){}
};
window.document.location = window.location;
window.navigator = {
  userAgent:"__UA__",
  appVersion:"5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
  platform:"Linux x86_64",
  vendor:"Google Inc.",
  language:"en-US",
  languages:["en-US","en"],
  webdriver:undefined,
  hardwareConcurrency:8,
  deviceMemory:8,
  maxTouchPoints:0,
  plugins:{length:3},
  mimeTypes:{length:2},
  connection:{effectiveType:"4g",rtt:50,downlink:10,saveData:false},
  userAgentData:{brands:[{brand:"Chromium",version:"131"},{brand:"Google Chrome",version:"131"},{brand:"Not_A Brand",version:"24"}],mobile:false,platform:"Linux"},
  sendBeacon:function(u,d){ window.__beacons.push(String(u)); return true; }
};
window.screen = { width:1920, height:1080, availWidth:1920, availHeight:1040, colorDepth:24, pixelDepth:24 };
window.innerWidth = 1920;
window.innerHeight = 969;
window.outerWidth = 1920;
window.outerHeight = 1040;
window.devicePixelRatio = 1;
window.performance = {
  now:function(){ return Date.now() - window.__now0; },
  timing:{navigationStart:window.__now0,responseStart:window.__now0,loadEventEnd:window.__now0},
  timeOrigin:window.__now0,
  navigation:{type:0},
  memory:{usedJSHeapSize:10000000,totalJSHeapSize:20000000,jsHeapSizeLimit:2000000000},
  getEntriesByType:function(){ return []; }
};
window.google = { c:{e:function(){},tick:function(){},log:function(){}}, tick:function(){}, log:function(){}, sn:"", kEI:"", stvsc:null, au:"", timers:{}, kOPI:null };
window.trustedTypes = { createPolicy:function(name,rules){ var id=function(v){ return String(v); }; return { createHTML:id, createScript:id, createScriptURL:id }; } };
var __mkStorage = function(){ var d = {}; return { getItem:function(k){ return d[String(k)] || null; }, setItem:function(k,v){ d[String(k)] = String(v); }, removeItem:function(k){ delete d[String(k)]; }, clear:function(){ d = {}; }, key:function(i){ return null; }, length:0 }; };
window.localStorage = __mkStorage();
window.sessionStorage = __mkStorage();
window.history = { length:1, replaceState:function(){}, pushState:function(){} };
window.matchMedia = function(q){ return { matches:false, media:String(q), addListener:function(){}, removeListener:function(){}, addEventListener:function(){}, removeEventListener:function(){} }; };
window.Image = function(){ this.src = ""; };
window.URL = function(u,b){ this.href = String(u); this.search = ""; this.pathname = ""; this.origin = ""; this.toString = function(){ return this.href; }; };
window.crypto = { getRandomValues:function(a){ for (var i=0; i<a.length; i++){ a[i] = i & 255; } return a; } };
window.chrome = {};
window.atob = window.atob || function(input){
  var chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=";
  var str = String(input).split("-").join("+").split("_").join("/");
  var output = "";
  var i = 0;
  while (i < str.length) {
    var c1 = chars.indexOf(str.charAt(i++));
    var c2 = chars.indexOf(str.charAt(i++));
    var c3 = chars.indexOf(str.charAt(i++));
    var c4 = chars.indexOf(str.charAt(i++));
    var n = (c1 << 18) | (c2 << 12) | ((c3 & 63) << 6) | (c4 & 63);
    output += String.fromCharCode((n >> 16) & 255);
    if (c3 != 64) output += String.fromCharCode((n >> 8) & 255);
    if (c4 != 64) output += String.fromCharCode(n & 255);
  }
  return output;
};
window.btoa = window.btoa || function(s){ return String(s); };
window.addEventListener = function(){};
window.removeEventListener = function(){};
window.postMessage = function(){};
window.open = function(){ return null; };
window.close = function(){};
window.onerror = null;
window.__capture = function(){ return JSON.stringify({cookie:window.__cookie,redirect:window.__redirect,beacons:window.__beacons}); };
'

fn bigo_google_js_solve(html string, page_url string) BigoGoogleJsResult {
	scripts := bigo_google_scripts(html)
	if scripts.len == 0 {
		return BigoGoogleJsResult{
			err: 'no inline scripts'
		}
	}
	rt := qjs.new_runtime()
	if rt == 0 {
		return BigoGoogleJsResult{
			err: 'qjs runtime failed'
		}
	}
	qjs.set_memory_limit(rt, 64 * 1024 * 1024)
	qjs.set_max_stack_size(rt, 4 * 1024 * 1024)
	ctx := qjs.new_context(rt)
	if ctx == 0 {
		qjs.free_runtime(rt)
		return BigoGoogleJsResult{
			err: 'qjs context failed'
		}
	}
	defer {
		qjs.free_context(ctx)
		qjs.free_runtime(rt)
	}
	qjs.add_intrinsic_eval(ctx)
	search := if qi := page_url.index('?') { page_url[qi..] } else { '' }
	prelude := bigo_google_js_prelude.replace('__PAGE_URL__', page_url).replace('__PAGE_SEARCH__',
		search).replace('__UA__', bigo_user_agent)
	err := bigo_qjs_eval(ctx, prelude, 'prelude.js')
	if err != '' {
		return BigoGoogleJsResult{
			err: 'prelude: ${err}'
		}
	}
	for i, script in scripts {
		serr := bigo_qjs_eval(ctx, script, 'google_${i}.js')
		if serr != '' {
			return BigoGoogleJsResult{
				err: 'script ${i}: ${serr}'
			}
		}
	}
	bigo_qjs_run_jobs(rt)
	terr := bigo_qjs_eval(ctx, 'window.__runTimers()', 'timers.js')
	if terr != '' {
		return BigoGoogleJsResult{
			err: 'timers: ${terr}'
		}
	}
	bigo_qjs_run_jobs(rt)
	capture_text := bigo_qjs_eval_string(ctx, 'window.__capture()', 'capture.js') or {
		return BigoGoogleJsResult{
			err: 'capture: ${err.msg()}'
		}
	}
	capture := json.decode[BigoGoogleJsCapture](capture_text) or {
		return BigoGoogleJsResult{
			err: 'capture json: ${err.msg()}'
		}
	}
	sg_ss := bigo_cookie_value(capture.cookie, 'SG_SS')
	redirect := if capture.redirect != '' {
		bigo_resolve_url(page_url, capture.redirect)
	} else {
		''
	}
	if sg_ss == '' && redirect == '' {
		return BigoGoogleJsResult{
			err: 'no SG_SS or redirect'
		}
	}
	return BigoGoogleJsResult{
		ok:       true
		sg_ss:    sg_ss
		redirect: redirect
	}
}

fn bigo_qjs_eval(ctx voidptr, code string, name string) string {
	v := qjs.eval(ctx, code.str, u64(code.len), name.str, 0)
	if qjs.is_exception(v) {
		ex := qjs.get_exception(ctx)
		return bigo_qjs_value_string(ctx, ex)
	}
	return ''
}

fn bigo_qjs_eval_string(ctx voidptr, code string, name string) !string {
	v := qjs.eval(ctx, code.str, u64(code.len), name.str, 0)
	if qjs.is_exception(v) {
		ex := qjs.get_exception(ctx)
		return error(bigo_qjs_value_string(ctx, ex))
	}
	return bigo_qjs_value_string(ctx, v)
}

fn bigo_qjs_value_string(ctx voidptr, v qjs.JSValue) string {
	p := qjs.to_c_string(ctx, v)
	if isnil(p) {
		return ''
	}
	s := unsafe { cstring_to_vstring(p) }
	qjs.free_c_string(ctx, p)
	return s
}

fn bigo_qjs_run_jobs(rt voidptr) {
	mut pctx := voidptr(0)
	for _ in 0 .. 100 {
		if !qjs.is_job_pending(rt) {
			break
		}
		qjs.execute_pending_job(rt, &pctx)
	}
}

fn bigo_google_scripts(html string) []string {
	doc := htmpar.gumbo_new_document(html) or { return [] }
	defer {
		doc.free()
	}
	root := doc.root()
	if root.is_nil() {
		return []
	}
	mut nodes := []htmpar.GumboNodeRef{}
	bigo_html_find_tag(root, 'script', mut nodes, 0)
	mut out := []string{}
	for n in nodes {
		if n.attr('src') != '' {
			continue
		}
		text := bigo_html_raw_text(n)
		if text.trim_space() != '' {
			out << text
		}
	}
	return out
}

fn bigo_html_raw_text(n htmpar.GumboNodeRef) string {
	mut parts := []string{}
	bigo_html_raw_text_into(n, mut parts, 0)
	return parts.join('')
}

fn bigo_html_raw_text_into(n htmpar.GumboNodeRef, mut parts []string, depth int) {
	if depth > 20 || n.is_nil() {
		return
	}
	t := n.type_id()
	if t == 2 || t == 3 || t == 5 {
		parts << n.text()
	}
	for child in n.children() {
		bigo_html_raw_text_into(child, mut parts, depth + 1)
	}
}

fn bigo_cookie_value(cookie string, name string) string {
	for part in cookie.split(';') {
		kv := part.trim_space()
		if kv.starts_with(name + '=') {
			return kv[name.len + 1..].trim_space()
		}
	}
	return ''
}
