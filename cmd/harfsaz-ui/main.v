module main

import ui2
import harfsaz.ui

const editor_vml = $embed_file('editor.vml').to_string()

fn main() {
	ui2.run_vml[ui.App](
		source: editor_vml
		model:  ui.App{}
		title:  'HarfSaz'
		width:  1100
		height: 720
	) or { panic(err) }
}
