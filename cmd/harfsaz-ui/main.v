module main

import os
import ui2
import harfsaz.ui

const editor_vml = $embed_file('editor.vml').to_string()

fn main() {
	if os.args.contains('--selftest') {
		ui2.new_vml_app(editor_vml, ui.App{}) or {
			eprintln('FAIL: editor VML invalid: ${err}')
			exit(1)
		}
		println('OK: editor VML valid')
		return
	}
	ui2.run_vml[ui.App](
		source: editor_vml
		model:  ui.App{}
		title:  'HarfSaz'
		width:  1100
		height: 720
	) or { panic(err) }
}
