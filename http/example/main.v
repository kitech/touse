module main

import touse.http

struct Message {
	name string
}

fn index(mut req http.Request, mut res http.Response) ! {
	res.html('<h1>touse/http</h1>')
}

fn hello(mut req http.Request, mut res http.Response) ! {
	res.json(Message{
		name: 'touse'
	})
}

fn echo(mut req http.Request, mut res http.Response) ! {
	msg := req.json[Message]()!
	res.json(msg)
}

fn main() {
	mut server := http.new_server(http.Config{
		host: '127.0.0.1'
		port: 8080
	})
	server.get('/', index)
	server.get('/hello', hello)
	server.post('/echo', echo)
	server.run() or { eprintln('http: ${err}') }
}
