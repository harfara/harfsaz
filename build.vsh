import os

// build.vsh builds the three HarfSaz frontends into the repository root.
// Run with: v run build.vsh

fn run(cmd string) {
	println('> ${cmd}')
	if os.system(cmd) != 0 {
		eprintln('failed: ${cmd}')
		exit(1)
	}
}

exe := $if windows { '.exe' } $else { '' }
run('v build -o harfsaz${exe} cmd/harfsaz')
run('v build -o harfsaz-web${exe} cmd/harfsaz-web')
run('v build -o harfsaz-ui${exe} cmd/harfsaz-ui')
println('built harfsaz, harfsaz-web and harfsaz-ui')
