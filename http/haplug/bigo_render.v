module haplug

const bigo_html = $embed_file('bigo.html').to_string()
const bigo_css = $embed_file('bigo.css').to_string()
const bigo_js = $embed_file('bigo.js').to_string()

fn bigo_selected_engines(q BigoQuery) []string {
	if q.none {
		return []
	}
	if q.all {
		return bigo_engine_ids()
	}
	if q.engines.len > 0 {
		return q.engines
	}
	if q.q == '' {
		return bigo_engine_ids()
	}
	return []
}

fn bigo_render_page(query BigoQuery, results []BigoEngineResult, message string) string {
	mut content := ''
	if message != '' {
		content += '<p class="bigo-error">${bigo_html_escape(message)}</p>'
	}
	content += bigo_render_form(query)
	if results.len > 0 {
		content += bigo_render_summary(results)
		content += bigo_render_results(results)
	}
	content += '<p class="bigo-footer">Results are fetched from public search pages. '
	content += 'No API keys, no accounts, no persistent cookies.</p>'
	content += '<script type="text/javascript">\n' + bigo_js + '\n</script>'
	mut out := bigo_html
	out = out.replace('<!--BIGO_CONTENT-->', content)
	return out
}

fn bigo_render_form(q BigoQuery) string {
	selected := bigo_selected_engines(q)
	mut out := '<form id="bigo-form" class="bigo-form" method="get" action="/bigo/search">'
	out += '<p><label for="bigo-q">Query</label> '
	out += '<input type="text" id="bigo-q" name="q" size="48" value="${bigo_html_escape(q.q)}"> '
	out += '<button type="submit" name="mode" value="selected">Search selected</button>'
	out += '<button type="submit" name="mode" value="all">Search all</button></p>'
	out += '<fieldset><legend>Engines</legend>'
	for e in bigo_engine_list() {
		checked := if e.id in selected { ' checked' } else { '' }
		out += '<label for="bigo-engine-${e.id}">'
		out += '<input type="checkbox" id="bigo-engine-${e.id}" name="engine" value="${e.id}"${checked}> '
		out += '${bigo_html_escape(e.label)}</label> '
	}
	out += '</fieldset>'
	out += '</form>'
	mut ids := []string{}
	for e in bigo_engine_list() {
		ids << "'${e.id}'"
	}
	out += '<script type="text/javascript">var bigoEngineIds = [${ids.join(',')}];</script>'
	// A separate form keeps the toggle buttons out of the search form; the
	// page reloads with the new selection, which is what NetSurf can do.
	out += '<form class="bigo-form" method="get" action="/bigo">'
	if q.q != '' {
		out += '<input type="hidden" name="q" value="${bigo_html_escape(q.q)}">'
	}
	out += '<p><button type="submit" name="mode" value="all" id="bigo-check-all">Check all</button>'
	out += '<button type="submit" name="mode" value="none" id="bigo-check-none">Clear</button>'
	out += '<span class="bigo-meta">Selecting reloads the page with the new state.</span></p>'
	out += '</form>'
	return out
}

fn bigo_format_bytes(n int) string {
	if n < 1024 {
		return '${n} B'
	}
	if n < 1024 * 1024 {
		return '${f64(n) / 1024.0:.1f} KB'
	}
	return '${f64(n) / (1024.0 * 1024.0):.1f} MB'
}

fn bigo_render_summary(results []BigoEngineResult) string {
	mut total_bytes := 0
	mut slowest := i64(0)
	for r in results {
		total_bytes += r.bytes
		if r.elapsed_ms > slowest {
			slowest = r.elapsed_ms
		}
	}
	return '<p class="bigo-meta">Backend: ${results.len} engines, slowest ${slowest} ms, ${bigo_format_bytes(total_bytes)} downloaded.</p>'
}

fn bigo_render_results(results []BigoEngineResult) string {
	mut out := ''
	for r in results {
		out += '<div class="bigo-engine">'
		out += '<h2>${bigo_html_escape(r.label)}'
		js := if r.warm_scripts > 0 {
			', js ${r.warm_scripts}/${r.warm_ms} ms/${r.warm_lines} lines'
		} else {
			''
		}
		if r.err != '' {
			out += ' <span class="bigo-meta">error, ${r.elapsed_ms} ms, ${bigo_format_bytes(r.bytes)}${js}</span>'
		} else {
			fallback := if r.fallback { ', HTML fallback' } else { '' }
			out += ' <span class="bigo-meta">${r.results.len} results, ${r.elapsed_ms} ms, ${bigo_format_bytes(r.bytes)}${js}${fallback}</span>'
		}
		out += '</h2>'
		if r.err != '' {
			out += '<p class="bigo-error">${bigo_html_escape(r.err)}</p>'
		} else if r.results.len == 0 {
			out += '<p class="bigo-meta">No results.</p>'
		} else {
			out += '<ol class="bigo-results">'
			for item in r.results {
				out += '<li><a href="${bigo_html_escape(item.url)}" rel="nofollow">${bigo_html_escape(item.title)}</a>'
				if item.snippet != '' {
					out += '<p class="bigo-snippet">${bigo_html_escape(item.snippet)}</p>'
				}
				display_url := if item.source != '' { item.source } else { bigo_url_host(item.url) }
				out += '<div class="bigo-url">${bigo_html_escape(display_url)}</div></li>'
			}
			out += '</ol>'
		}
		out += '</div>'
	}
	return out
}
