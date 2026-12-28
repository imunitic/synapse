//! `synapse-wrap`: stands in for a harness, or for `synapse-pipeline`, in the app's terminals. `wrap` does the work.

fn main() {
    let mut args = std::env::args_os();
    let argv0 = args.next().unwrap_or_default();
    std::process::exit(synapse_desktop_host::wrap::run(&argv0, args.collect()));
}
