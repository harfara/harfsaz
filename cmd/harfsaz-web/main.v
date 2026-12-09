module main

import os
import net.http
import harfsaz.web

fn main() {
	port := if p := os.getenv_opt('HARFSAZ_PORT') { p } else { '8060' }
	mut server := &http.Server{
		addr:                 '127.0.0.1:${port}'
		handler:              web.new_handler()
		worker_num:           1
		show_startup_message: false
	}
	println('HarfSaz web on http://127.0.0.1:${port}')
	server.listen_and_serve()
}
