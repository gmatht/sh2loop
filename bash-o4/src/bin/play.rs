use std::path::PathBuf;
use std::process::{Command, Stdio};

// `play` — run play.sh with this binary's arguments, unchanged.
//
// play.sh owns every launch flag (`--fps`, `--size`, `--native`, ... and its
// own `--` for game arguments), so there is nothing to interpret here. No
// arguments means the interactive game, and the offscreen GPU measurement is
// play.sh's `--fps`, not the driver's `--fb-proof`: play.sh forwards an
// unknown flag to the game, which ignores it, so a `--fb-proof` argument
// through this wrapper has never measured anything.
fn main() {
    let script = PathBuf::from("play.sh");

    let status = Command::new("/bin/bash")
        .arg(&script)
        .args(std::env::args_os().skip(1))
        .stdin(Stdio::null())
        .status()
        .unwrap_or_else(|e| {
            eprintln!("bash-O4: failed to run {script:?}: {e}");
            std::process::exit(127);
        });
    std::process::exit(status.code().unwrap_or(1));
}
