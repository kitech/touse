module anget

// The frontend is embedded into the executable at compile time.
const anget_html = $embed_file('anget.html').to_string()
const anget_css = $embed_file('anget.css').to_string()
const anget_js = $embed_file('anget.js').to_string()
