module haplug

import touse.xml

fn bigo_looks_like_xml(body string) bool {
	s := body.trim_space()
	return s.starts_with('<?xml') || s.starts_with('<rss') || s.starts_with('<feed')
}

fn bigo_parse_bing_rss(body string) ![]BigoResult {
	doc := xml.parse_document(bigo_strip_xml_decl(body))
	if doc == vnil {
		return error('xml parse failed')
	}
	defer {
		doc.free()
	}
	root := doc.root()
	if root == vnil {
		return error('xml root missing')
	}
	mut items := []&xml.Node2{}
	bigo_xml_find_all(root, 'item', mut items, 0)
	mut out := []BigoResult{}
	for item in items {
		title := bigo_xml_child_text(item, 'title')
		link := bigo_xml_child_text(item, 'link')
		desc := bigo_xml_child_text(item, 'description')
		url := bigo_clean_url(link)
		if url == '' || title.trim_space() == '' {
			continue
		}
		snippet := bigo_trim_snippet(bigo_strip_tags(bigo_html_unescape(desc)), title)
		out << BigoResult{
			title:   bigo_normalize_space(bigo_html_unescape(title))
			url:     url
			snippet: snippet
		}
	}
	return out
}

fn bigo_strip_xml_decl(body string) string {
	mut s := body.trim_space()
	if s.starts_with('<?xml') {
		if end := s.index('?>') {
			s = s[end + 2..].trim_space()
		}
	}
	return s
}

fn bigo_xml_find_all(node &xml.Node2, name string, mut out []&xml.Node2, depth int) {
	if depth > 100 || node == vnil {
		return
	}
	if node.name() == name {
		out << node
	}
	for i in 0 .. node.count() {
		child := node.at(i)
		if child != vnil {
			bigo_xml_find_all(child, name, mut out, depth + 1)
		}
	}
}

fn bigo_xml_child_text(node &xml.Node2, name string) string {
	for i in 0 .. node.count() {
		child := node.at(i)
		if child != vnil && child.name() == name {
			return bigo_xml_text_deep(child, 0)
		}
	}
	return ''
}

fn bigo_xml_text_deep(node &xml.Node2, depth int) string {
	if depth > 50 || node == vnil {
		return ''
	}
	mut out := node.content()
	for i in 0 .. node.count() {
		child := node.at(i)
		if child != vnil {
			out += bigo_xml_text_deep(child, depth + 1)
		}
	}
	return out
}
