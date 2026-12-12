module haplug

import time
import touse.htmpar
import touse.qjs

// BigoWarmup is the best-effort browser warm-up done before each engine
// search: open the engine home page, run its inline scripts in qjs and carry
// the resulting cookies into the search request.
struct BigoWarmup {
mut:
	bytes    int
	scripts  int
	cookies  int
	js_ms    i64
	js_lines int
	err      string
}

// BigoWarmRun is the outcome of executing the collected scripts.
struct BigoWarmRun {
	cookie string
	err    string
	lines  int
	ms     i64
}

// BigoWarmScript is one script of the home page in document order. External
// entries keep the raw src; bigo_warmup_resolve makes it absolute.
struct BigoWarmScript {
	inline bool
	text   string
	url    string
}

const bigo_warm_script_count = 8
const bigo_warm_external_count = 4
const bigo_warm_script_max = 128 * 1024
const bigo_warm_total_max = 256 * 1024
const bigo_warm_js_seconds = 3

struct BigoWarmDeadline {
mut:
	until i64
}

// bigo_warm_interrupt stops runaway home page scripts: QuickJS calls it
// periodically and aborts the evaluation when it returns non-zero.
fn bigo_warm_interrupt(opaque voidptr) int {
	d := unsafe { &BigoWarmDeadline(opaque) }
	if time.now().unix() >= d.until {
		return 1
	}
	return 0
}

// bigo_warm_js_prelude is the browser shim for home page scripts. It records
// document.cookie writes and queues timers, which run after all scripts.
const bigo_warm_js_prelude = '
var window = globalThis;
window.window = window;
window.self = window;
window.top = window;
window.parent = window;
window.frames = window;
window.name = "";
window.closed = false;
window.__cookie = "";
window.__timers = [];
window.__now0 = Date.now();
window.console = { log:function(){}, error:function(){}, warn:function(){}, info:function(){}, debug:function(){}, trace:function(){}, assert:function(){}, dir:function(){}, table:function(){}, group:function(){}, groupEnd:function(){}, time:function(){}, timeEnd:function(){} };
window.setTimeout = function(fn, ms){ if (typeof fn === "function") window.__timers.push(fn); return window.__timers.length; };
window.setInterval = window.setTimeout;
window.requestAnimationFrame = window.setTimeout;
window.requestIdleCallback = window.setTimeout;
window.queueMicrotask = window.setTimeout;
window.clearTimeout = function(id){};
window.clearInterval = function(id){};
window.cancelAnimationFrame = function(id){};
window.__runTimers = function(){ var t = window.__timers; window.__timers = []; for (var i=0; i<t.length && i<50; i++){ try{ t[i](); }catch(e){} } };
window.onload = null;
window.onerror = null;
window.onunload = null;
window.onbeforeunload = null;
window.onresize = null;
window.onscroll = null;
window.onhashchange = null;
window.onpopstate = null;
window.onmessage = null;
window.onblur = null;
window.onfocus = null;
window.onpageshow = null;
window.onpagehide = null;
window.onvisibilitychange = null;
window.ononline = null;
window.onoffline = null;
window.onstorage = null;
window.onreadystatechange = null;
var __warmMissing = function(t, k){ if (k in t) { return t[k]; } if (typeof k === "symbol") { return undefined; } return ""; };
var __warmText = function(t){ return { nodeType:3, nodeName:"#text", nodeValue:String(t), data:String(t), textContent:String(t), parentNode:null, childNodes:[], appendChild:function(){}, removeChild:function(){}, cloneNode:function(){ return this; } }; };
var __warmNode = function(tag){
  var el = {
    nodeType: 1,
    nodeName: String(tag || "div").toUpperCase(),
    tagName: String(tag || "div").toUpperCase(),
    id: "", className: "", title: "", lang: "", dir: "", hidden: false,
    style: {}, dataset: {}, attributes: {},
    children: [], childNodes: [], parentNode: null,
    firstChild: null, lastChild: null, nextSibling: null, previousSibling: null,
    get parentElement(){ return el.parentNode || __warmNode("div"); },
    get nextElementSibling(){ return __warmNode("div"); },
    get previousElementSibling(){ return __warmNode("div"); },
    innerHTML: "", outerHTML: "", textContent: "", innerText: "", value: "",
    offsetWidth: 0, offsetHeight: 0, offsetTop: 0, offsetLeft: 0, offsetParent: null,
    clientWidth: 0, clientHeight: 0, scrollWidth: 0, scrollHeight: 0, scrollTop: 0, scrollLeft: 0,
    setAttribute:function(k,v){ el.attributes[String(k)] = String(v); },
    getAttribute:function(k){ var v = el.attributes[String(k)]; return v === undefined ? null : v; },
    removeAttribute:function(k){ delete el.attributes[String(k)]; },
    hasAttribute:function(k){ return el.attributes[String(k)] !== undefined; },
    appendChild:function(c){ if (c) { c.parentNode = el; el.childNodes.push(c); el.children.push(c); el.firstChild = el.childNodes[0]; el.lastChild = c; } return c; },
    insertBefore:function(c, ref){ return el.appendChild(c); },
    removeChild:function(c){ return c; },
    replaceChild:function(c, old){ return old; },
    cloneNode:function(){ return __warmNode(tag); },
    addEventListener:function(){}, removeEventListener:function(){}, dispatchEvent:function(){ return true; },
    focus:function(){}, blur:function(){}, click:function(){}, submit:function(){}, reset:function(){},
    getElementsByTagName:function(){ return []; }, getElementsByClassName:function(){ return []; },
    querySelector:function(){ return null; }, querySelectorAll:function(){ return []; },
    contains:function(){ return false; }, matches:function(){ return false; },
    getBoundingClientRect:function(){ return { top:0, left:0, right:0, bottom:0, width:0, height:0, x:0, y:0 }; }
  };
  el.classList = {
    add:function(c){ el.className = (el.className ? el.className + " " : "") + c; },
    remove:function(c){ el.className = String(el.className).split(" ").filter(function(x){ return x !== c; }).join(" "); },
    contains:function(c){ return String(" " + el.className + " ").indexOf(" " + c + " ") >= 0; },
    toggle:function(c){ if (el.classList.contains(c)) { el.classList.remove(c); return false; } el.classList.add(c); return true; },
    item:function(i){ return String(el.className).split(" ")[i] || null; },
    length: 0
  };
  el.dataset = new Proxy({}, {
    get: __warmMissing,
    set: function(t, k, v){ t[String(k)] = String(v); return true; }
  });
  el.attributes.getNamedItem = function(k){ var v = el.attributes[String(k)]; return v === undefined ? null : { name:String(k), nodeName:String(k), value:v, nodeValue:v }; };
  el.attributes.setNamedItem = function(a){ if (a) { el.attributes[String(a.name)] = String(a.value); } return a; };
  el.attributes.removeNamedItem = function(k){ delete el.attributes[String(k)]; return null; };
  el.attributes.item = function(i){ var ks = Object.keys(el.attributes); return i < ks.length ? el.attributes[ks[i]] : null; };
  el.getElementsByName = function(){ return []; };
  el.closest = function(){ return null; };
  el.compareDocumentPosition = function(){ return 0; };
  el.isEqualNode = function(){ return false; };
  el.normalize = function(){};
  el.scrollIntoView = function(){};
  el.insertAdjacentHTML = function(){};
  return el;
};
window.document = {
  get cookie(){ return window.__cookie; },
  set cookie(v){
    var pair = String(v).split(";")[0];
    if (pair) { window.__cookie = window.__cookie ? window.__cookie + "; " + pair : pair; }
  },
  getElementById:function(id){ return null; },
  getElementsByTagName:function(){ return []; },
  getElementsByClassName:function(){ return []; },
  getElementsByName:function(){ return []; },
  querySelector:function(){ return null; },
  querySelectorAll:function(){ return []; },
  createElement:function(t){ return __warmNode(t); },
  createTextNode:function(t){ return __warmText(t); },
  createComment:function(t){ return __warmText(t); },
  createDocumentFragment:function(){ return __warmNode("fragment"); },
  createEvent:function(){ return { initEvent:function(){}, preventDefault:function(){}, stopPropagation:function(){} }; },
  addEventListener:function(){}, removeEventListener:function(){}, dispatchEvent:function(){ return true; },
  body:__warmNode("body"), head:__warmNode("head"), documentElement:__warmNode("html"),
  readyState:"complete", hidden:false, visibilityState:"visible",
  referrer:"", URL:"__PAGE_URL__", domain:"__PAGE_HOST__", title:"",
  characterSet:"UTF-8", charset:"UTF-8", contentType:"text/html",
  currentScript:__warmNode("script"),
  scripts:[], forms:[], images:[], links:[], anchors:[], embeds:[], plugins:[], styleSheets:[],
  defaultView:window, activeElement:null, compatMode:"CSS1Compat",
  implementation:{ hasFeature:function(){ return true; }, createHTMLDocument:function(){ return window.document; } },
  createElementNS:function(ns, t){ return __warmNode(t); },
  createAttribute:function(n){ return { name:String(n), value:"" }; },
  importNode:function(n){ return n; },
  adoptNode:function(n){ return n; },
  getSelection:function(){ return { rangeCount:0, removeAllRanges:function(){}, addRange:function(){}, toString:function(){ return ""; } }; },
  hasFocus:function(){ return true; },
  execCommand:function(){ return false; },
  fonts:{ ready:null, add:function(){} }
};
window.location = {
  href:"__PAGE_URL__", protocol:"https:", host:"__PAGE_HOST__", hostname:"__PAGE_HOST__",
  port:"", pathname:"/", search:"__PAGE_SEARCH__", hash:"", origin:"__PAGE_ORIGIN__",
  replace:function(){}, assign:function(){}, reload:function(){}
};
window.document.location = window.location;
window.navigator = {
  userAgent:"__UA__", appName:"Netscape", appVersion:"5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
  platform:"Win32", vendor:"Google Inc.", product:"Gecko", language:"en-US", languages:["en-US","en"],
  cookieEnabled:true, onLine:true, webdriver:undefined, hardwareConcurrency:8, deviceMemory:8, maxTouchPoints:0,
  plugins:{ length:0 }, mimeTypes:{ length:0 },
  connection:{ effectiveType:"4g", rtt:50, downlink:10, saveData:false },
  userAgentData:{ brands:[{ brand:"Chromium", version:"131" }, { brand:"Not_A Brand", version:"24" }], mobile:false, platform:"Windows" },
  sendBeacon:function(){ return true; }, javaEnabled:function(){ return false; }
};
window.screen = { width:1920, height:1080, availWidth:1920, availHeight:1040, colorDepth:24, pixelDepth:24 };
window.innerWidth = 1920;
window.innerHeight = 969;
window.outerWidth = 1920;
window.outerHeight = 1040;
window.devicePixelRatio = 1;
window.performance = {
  now:function(){ return Date.now() - window.__now0; },
  timeOrigin:window.__now0,
  timing:{ navigationStart:window.__now0, responseStart:window.__now0, loadEventEnd:window.__now0 },
  navigation:{ type:0 },
  memory:{ usedJSHeapSize:10000000, totalJSHeapSize:20000000, jsHeapSizeLimit:2000000000 },
  getEntriesByType:function(){ return []; }, getEntriesByName:function(){ return []; },
  mark:function(){}, measure:function(){}
};
var __mkStorage = function(){
  var d = {};
  var api = {
    getItem:function(k){ k = String(k); return Object.prototype.hasOwnProperty.call(d, k) ? d[k] : null; },
    setItem:function(k,v){ d[String(k)] = String(v); },
    removeItem:function(k){ delete d[String(k)]; },
    clear:function(){ d = {}; },
    key:function(i){ var ks = Object.keys(d); return i < ks.length ? ks[i] : null; },
    get length(){ return Object.keys(d).length; }
  };
  return new Proxy(api, {
    get: function(t, k){
      if (k in t) { return t[k]; }
      if (typeof k === "symbol") { return undefined; }
      return Object.prototype.hasOwnProperty.call(d, k) ? d[k] : "";
    },
    set: function(t, k, v){ d[String(k)] = String(v); return true; }
  });
};
window.localStorage = __mkStorage();
window.sessionStorage = __mkStorage();
window.history = { length:1, state:null, replaceState:function(){}, pushState:function(){}, back:function(){}, forward:function(){}, go:function(){} };
window.addEventListener = function(){};
window.removeEventListener = function(){};
window.dispatchEvent = function(){ return true; };
window.matchMedia = function(q){ return { matches:false, media:String(q), addListener:function(){}, removeListener:function(){}, addEventListener:function(){}, removeEventListener:function(){} }; };
window.crypto = { getRandomValues:function(a){ for (var i=0; i<a.length; i++){ a[i] = i & 255; } return a; } };
window.atob = function(input){
  var chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=";
  var str = String(input);
  while (str.charAt(str.length - 1) == "=") { str = str.slice(0, -1); }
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
window.btoa = function(input){
  var chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  var str = String(input);
  var output = "";
  for (var i = 0; i < str.length; i += 3) {
    var c1 = str.charCodeAt(i);
    var c2 = str.charCodeAt(i + 1);
    var c3 = str.charCodeAt(i + 2);
    output += chars.charAt(c1 >> 2);
    output += chars.charAt(((c1 & 3) << 4) | ((c2 || 0) >> 4));
    output += isNaN(c2) ? "=" : chars.charAt(((c2 & 15) << 2) | ((c3 || 0) >> 6));
    output += isNaN(c3) ? "=" : chars.charAt(c3 & 63);
  }
  return output;
};
window.Image = function(){ return __warmNode("img"); };
window.Audio = function(){ return __warmNode("audio"); };
window.URL = function(u, b){
  var href = String(u);
  var base = window.location.href;
  if (b !== undefined) { base = typeof b === "string" ? b : (b && b.href ? String(b.href) : base); }
  var hasScheme = function(s){ var i = s.indexOf(":"); return i > 0 && s.slice(0, i).indexOf("/") < 0; };
  if (!hasScheme(href)) {
    if (href.charAt(0) === "/") {
      var b1 = base.indexOf("://");
      var b2 = base.indexOf("/", b1 + 3);
      var root = b2 < 0 ? base : base.slice(0, b2);
      href = root + href;
    } else {
      var dir = base.split("?")[0].split("#")[0];
      dir = dir.slice(0, dir.lastIndexOf("/") + 1);
      href = dir + href;
    }
  }
  this.href = href;
  var nohash = href.split("#");
  var noquery = nohash[0].split("?");
  var se = noquery[0].indexOf("://");
  var slash = se >= 0 ? noquery[0].indexOf("/", se + 3) : -1;
  var origin = se >= 0 ? (slash < 0 ? noquery[0] : noquery[0].slice(0, slash)) : "";
  this.protocol = href.split(":")[0] + ":";
  this.origin = origin;
  this.host = origin.slice(origin.indexOf("://") + 3);
  this.hostname = this.host.split(":")[0];
  this.port = this.host.indexOf(":") >= 0 ? this.host.slice(this.host.indexOf(":") + 1) : "";
  this.pathname = noquery[0].slice(origin.length) || "/";
  this.search = nohash[0].indexOf("?") >= 0 ? "?" + noquery.slice(1).join("?") : "";
  this.hash = nohash.length > 1 ? "#" + nohash.slice(1).join("#") : "";
  this.toString = function(){ return this.href; };
};
window.URL.createObjectURL = function(){ return "blob:warm"; };
window.URL.revokeObjectURL = function(){};
window.URLSearchParams = function(q){ this.get = function(){ return null; }; this.toString = function(){ return String(q || ""); }; };
window.Event = function(type, o){ this.type = String(type); this.bubbles = !!(o && o.bubbles); this.cancelable = !!(o && o.cancelable); this.defaultPrevented = false; this.preventDefault = function(){ this.defaultPrevented = true; }; this.stopPropagation = function(){}; };
window.CustomEvent = window.Event;
window.MouseEvent = window.Event;
window.KeyboardEvent = window.Event;
window.XMLHttpRequest = function(){
  this.readyState = 0; this.status = 0; this.responseText = ""; this.response = "";
  this.open = function(){ this.readyState = 1; };
  this.send = function(){};
  this.setRequestHeader = function(){};
  this.abort = function(){};
  this.addEventListener = function(){};
  this.getAllResponseHeaders = function(){ return ""; };
};
window.fetch = function(){ return new Promise(function(resolve){ resolve({ ok:true, status:200, text:function(){ return Promise.resolve(""); }, json:function(){ return Promise.resolve({}); } }); }); };
window.MutationObserver = function(cb){ this.observe = function(){}; this.disconnect = function(){}; this.takeRecords = function(){ return []; }; };
window.IntersectionObserver = window.MutationObserver;
window.ResizeObserver = window.MutationObserver;
window.TextEncoder = function(){ this.encode = function(s){ var a = []; for (var i=0; i<String(s).length; i++){ a.push(String(s).charCodeAt(i) & 255); } return a; }; };
window.TextDecoder = function(){ this.decode = function(a){ var s = ""; for (var i=0; a && i<a.length; i++){ s += String.fromCharCode(a[i]); } return s; }; };
window.AbortController = function(){ this.signal = { aborted:false, addEventListener:function(){} }; this.abort = function(){ this.signal.aborted = true; }; };
window.structuredClone = function(v){ return v; };
window.getComputedStyle = function(el){ return { getPropertyValue:function(){ return ""; } }; };
window.Node = function(){};
window.Element = function(){};
window.HTMLElement = function(){};
window.DocumentFragment = function(){};
window.Intl = {
  DateTimeFormat:function(){ this.format = function(){ return ""; }; this.resolvedOptions = function(){ return { locale:"en-US", timeZone:"UTC", calendar:"gregory", numberingSystem:"latn" }; }; },
  NumberFormat:function(){ this.format = function(v){ return String(v); }; this.resolvedOptions = function(){ return { locale:"en-US", numberingSystem:"latn" }; }; },
  Collator:function(){ this.compare = function(a,b){ a = String(a); b = String(b); return a < b ? -1 : (a > b ? 1 : 0); }; this.resolvedOptions = function(){ return { locale:"en-US" }; }; }
};
window.DOMException = function(msg, name){ this.message = String(msg || ""); this.name = String(name || "Error"); };
window.DOMParser = function(){ this.parseFromString = function(){ return window.document; }; };
window.XMLSerializer = function(){ this.serializeToString = function(){ return ""; }; };
window.Headers = function(){ this.get = function(){ return null; }; this.set = function(){}; this.append = function(){}; this.has = function(){ return false; }; };
window.Request = function(u){ this.url = String(u); this.headers = new window.Headers(); };
window.Response = function(b){ this.ok = true; this.status = 200; this.text = function(){ return Promise.resolve(String(b || "")); }; this.json = function(){ return Promise.resolve({}); }; };
window.FormData = function(){ this.append = function(){}; this.set = function(){}; this.get = function(){ return null; }; this.has = function(){ return false; }; };
window.Blob = function(parts){ this.size = 0; this.type = ""; this.text = function(){ return Promise.resolve(""); }; };
window.File = function(parts, name){ this.name = String(name || ""); this.size = 0; };
window.FileReader = function(){ this.readAsText = function(){}; this.addEventListener = function(){}; };
window.CSS = { supports:function(){ return false; }, escape:function(s){ return String(s); } };
window.DOMRect = function(x, y, w, h){ this.x = x || 0; this.y = y || 0; this.width = w || 0; this.height = h || 0; this.top = this.y; this.left = this.x; this.right = this.x + this.width; this.bottom = this.y + this.height; };
window.DOMRectReadOnly = window.DOMRect;
window.HTMLCollection = function(){};
window.NamedNodeMap = function(){};
window.Range = function(){ this.selectNode = function(){}; this.createContextualFragment = function(h){ return __warmNode("div"); }; };
window.Selection = window.Range;
window.TreeWalker = function(){ this.nextNode = function(){ return null; }; };
window.customElements = { define:function(){}, get:function(){ return undefined; }, whenDefined:function(){ return Promise.resolve(); } };
window.Notification = function(){ this.close = function(){}; };
window.Notification.permission = "default";
window.Notification.requestPermission = function(){ return Promise.resolve("denied"); };
window.Worker = function(){ this.postMessage = function(){}; this.terminate = function(){}; this.addEventListener = function(){}; };
window.navigator.clipboard = { writeText:function(){ return Promise.resolve(); }, readText:function(){ return Promise.resolve(""); } };
window.scrollTo = function(){};
window.scrollBy = function(){};
window.scroll = function(){};
window.open = function(){ return null; };
window.close = function(){};
window.focus = function(){};
window.blur = function(){};
window.postMessage = function(){};
window.print = function(){};
window.alert = function(){};
window.confirm = function(){ return false; };
window.prompt = function(){ return null; };
window.chrome = { runtime: {}, csi:function(){}, loadTimes:function(){} };
'

// bigo_warmup never fails the search: every error is reported in the row only.
fn bigo_warmup(client &BigoClient, jar &CookieJar, engine string) BigoWarmup {
	mut w := BigoWarmup{}
	home := bigo_engine_home(engine)
	if home == '' {
		return w
	}
	host := bigo_url_host(home)
	if !bigo_host_allowed(engine, host) {
		w.err = 'host not allowed: ${host}'
		return w
	}
	f := client.fetch_raw(home, jar, bigo_user_agent) or {
		w.err = err.msg()
		return w
	}
	w.bytes = f.bytes
	scripts := bigo_warmup_scripts(f.body, client.html)
	if scripts.len == 0 {
		return w
	}
	w.scripts = scripts.len
	run := bigo_warmup_run_js(client, jar, home, scripts)
	w.js_ms = run.ms
	w.js_lines = run.lines
	if run.err != '' {
		w.err = run.err
		eprintln('[bigo] warmup ${engine}: ${run.err}')
	}
	w.cookies = bigo_warmup_seed_cookies(jar, host, run.cookie)
	return w
}

fn bigo_warmup_scripts(html string, state &BigoHtmlState) []BigoWarmScript {
	if !state.available() {
		return []
	}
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
	mut out := []BigoWarmScript{}
	mut total := 0
	mut externals := 0
	mut inline_count := 0
	mut seen := map[string]bool{}
	for n in nodes {
		if !bigo_warmup_script_type_ok(n.attr('type')) {
			continue
		}
		src := n.attr('src').trim_space()
		if src != '' {
			if externals >= bigo_warm_external_count || src in seen {
				continue
			}
			seen[src] = true
			externals++
			out << BigoWarmScript{
				inline: false
				url:    src
			}
			continue
		}
		text := bigo_warmup_node_text(n)
		if text.trim_space() == '' {
			continue
		}
		if text.len > bigo_warm_script_max {
			continue
		}
		if total + text.len > bigo_warm_total_max {
			continue
		}
		total += text.len
		out << BigoWarmScript{
			inline: true
			text:   text
		}
		inline_count++
		if inline_count >= bigo_warm_script_count {
			break
		}
	}
	return out
}

// bigo_warmup_resolve turns a script src into an absolute https URL without
// touching its query string.
fn bigo_warmup_resolve(page_url string, src string) string {
	s := src.trim_space()
	if s == '' {
		return ''
	}
	low := s.to_lower()
	if low.starts_with('https://') {
		return s
	}
	if low.starts_with('http://') {
		return ''
	}
	if s.starts_with('//') {
		return '${bigo_url_scheme(page_url)}:${s}'
	}
	if s.starts_with('/') {
		return '${bigo_url_origin(page_url)}${s}'
	}
	base := page_url.all_before('#').all_before('?')
	dir := base.all_before_last('/')
	if dir == '' {
		dir = base
	}
	return '${dir}/${s}'
}

// bigo_warmup_script_type_ok keeps JSON-LD, templates and import maps out of
// the JS executor; they are data, not scripts.
fn bigo_warmup_script_type_ok(typ string) bool {
	t := typ.trim_space().to_lower()
	if t == '' {
		return true
	}
	return t in ['text/javascript', 'application/javascript', 'application/ecmascript',
		'text/ecmascript', 'module']
}

// bigo_warmup_node_text joins the raw text of n and its descendants without
// normalizing whitespace, so the script keeps its original source.
fn bigo_warmup_node_text(n htmpar.GumboNodeRef) string {
	mut parts := []string{}
	bigo_warmup_collect_text(n, mut parts, 0)
	return parts.join('')
}

fn bigo_warmup_collect_text(n htmpar.GumboNodeRef, mut parts []string, depth int) {
	if depth > 200 || n.is_nil() {
		return
	}
	t := n.type_id()
	if t == 2 || t == 3 || t == 5 {
		parts << n.text()
	}
	for child in n.children() {
		bigo_warmup_collect_text(child, mut parts, depth + 1)
	}
}

fn bigo_warmup_run_js(client &BigoClient, jar &CookieJar, page_url string, scripts []BigoWarmScript) BigoWarmRun {
	rt := qjs.new_runtime()
	if rt == 0 {
		return BigoWarmRun{
			err: 'qjs runtime failed'
		}
	}
	defer {
		qjs.free_runtime(rt)
	}
	qjs.set_memory_limit(rt, 32 * 1024 * 1024)
	qjs.set_max_stack_size(rt, 2 * 1024 * 1024)
	deadline := BigoWarmDeadline{
		until: time.now().unix() + bigo_warm_js_seconds
	}
	qjs.set_interrupt_handler(rt, voidptr(bigo_warm_interrupt), voidptr(&deadline))
	ctx := qjs.new_context(rt)
	if ctx == 0 {
		return BigoWarmRun{
			err: 'qjs context failed'
		}
	}
	defer {
		qjs.free_context(ctx)
	}
	qjs.add_intrinsic_eval(ctx)
	prelude := bigo_warm_js_prelude.replace('__PAGE_URL__', page_url).replace('__PAGE_HOST__',
		bigo_url_host(page_url)).replace('__PAGE_ORIGIN__', bigo_url_origin(page_url)).replace('__PAGE_SEARCH__',
		if qi := page_url.index('?') { page_url[qi..] } else { '' }).replace('__UA__', bigo_user_agent)
	sw := time.new_stopwatch()
	perr := bigo_qjs_eval(ctx, prelude, 'warm_prelude.js')
	mut js_ms := sw.elapsed().milliseconds()
	if perr != '' {
		return BigoWarmRun{
			err: 'prelude: ${perr}'
			ms:  js_ms
		}
	}
	mut errs := []string{}
	mut total := 0
	mut lines := 0
	for i, script in scripts {
		code := if script.inline {
			script.text
		} else {
			url := bigo_warmup_resolve(page_url, script.url)
			if url == '' {
				errs << 'script ${i} (${script.url}): bad url'
				continue
			}
			f := client.fetch_raw(url, jar, bigo_user_agent) or {
				errs << 'script ${i} (${url}): ${err.msg()}'
				continue
			}
			if f.status != 200 {
				errs << 'script ${i} (${url}): http ${f.status}'
				continue
			}
			f.body
		}
		if code.len > bigo_warm_script_max {
			errs << 'script ${i}: too large'
			continue
		}
		if total + code.len > bigo_warm_total_max {
			continue
		}
		total += code.len
		lines += code.split_into_lines().len
		sw_script := time.new_stopwatch()
		serr := bigo_warmup_eval(ctx, code, 'warm_${i}.js')
		js_ms += sw_script.elapsed().milliseconds()
		if serr != '' {
			errs << 'script ${i}: ${serr}'
		}
	}
	bigo_qjs_run_jobs(rt)
	swt := time.new_stopwatch()
	bigo_qjs_eval(ctx, 'window.__runTimers()', 'warm_timers.js')
	js_ms += swt.elapsed().milliseconds()
	bigo_qjs_run_jobs(rt)
	cookie := bigo_qjs_eval_string(ctx, 'window.__cookie', 'warm_cookie.js') or { '' }
	mut msg := errs.join('; ')
	if msg.len > 512 {
		msg = msg[..512] + '...'
	}
	return BigoWarmRun{
		cookie: cookie
		err:    msg
		lines:  lines
		ms:     js_ms
	}
}

// bigo_warmup_eval is bigo_qjs_eval plus the exception stack, which names the
// failing script line.
fn bigo_warmup_eval(ctx voidptr, code string, name string) string {
	v := qjs.eval(ctx, code.str, u64(code.len), name.str, 0)
	if !qjs.is_exception(v) {
		return ''
	}
	ex := qjs.get_exception(ctx)
	mut msg := bigo_qjs_value_string(ctx, ex)
	stackv := qjs.get_property_str(ctx, ex, 'stack'.str)
	if !qjs.is_undefined(stackv) && !qjs.is_null(stackv) {
		stack := bigo_qjs_value_string(ctx, stackv)
		qjs.free_value(ctx, stackv)
		if stack != '' {
			msg += ' | ' + stack.replace('\n', ' ')
		}
	}
	if msg.len > 512 {
		msg = msg[..512] + '...'
	}
	snippet := bigo_warmup_error_snippet(code, msg)
	if snippet != '' {
		msg += ' [' + snippet + ']'
	}
	return msg
}

// bigo_warmup_error_snippet extracts the source line named by the exception
// stack ("warm_2.js:4:26").
fn bigo_warmup_error_snippet(code string, msg string) string {
	pos := msg.index('.js:') or { return '' }
	rest := msg[pos + 4..]
	colon := rest.index_u8(`:`)
	if colon <= 0 {
		return ''
	}
	line := rest[..colon].trim_space().int()
	if line <= 0 {
		return ''
	}
	lines := code.split_into_lines()
	if line > lines.len {
		return ''
	}
	s := lines[line - 1].trim_space()
	if s.len > 120 {
		s = s[..120] + '...'
	}
	return s
}

fn bigo_warmup_seed_cookies(jar &CookieJar, host string, cookie string) int {
	mut n := 0
	for part in cookie.split(';') {
		p := part.trim_space()
		if p == '' {
			continue
		}
		eq := p.index_u8(`=`)
		if eq <= 0 {
			continue
		}
		name := p[..eq].trim_space()
		value := p[eq + 1..].trim_space()
		if name == '' || value == '' {
			continue
		}
		if name.to_lower() in ['path', 'domain', 'expires', 'max-age', 'secure', 'httponly', 'samesite'] {
			continue
		}
		jar.seed(host, name, value)
		n++
	}
	return n
}
