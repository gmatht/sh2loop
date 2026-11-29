use std::path::PathBuf;
use std::process::{Command, Stdio};

fn main() {
    let script = PathBuf::from("play.sh");

    let args: Vec<String> = std::env::args_os().skip(1).map(|a| a.into_string().unwrap_or_default()).collect();
    let dash_pos = args.iter().position(|a| a == "--");
    let game_args = if let Some(pos) = dash_pos {
        &args[pos + 1..]
    } else {
        &args[..]
    };
    let has_fb_proof = args.iter().any(|a| a.starts_with("--fb-proof"));
    let _has_fps = args.iter().any(|a| a.starts_with("--fb-proof=fps:") || a.starts_with("--fb-proof=frames:"));
    if has_fb_proof {
        let status = Command::new("/bin/bash")
            .arg(&script)
            .arg("--")
            .args(game_args)
            .stdin(Stdio::null())
            .status()
            .unwrap_or_else(|e| {
                eprintln!("bash-O4: failed to run {script:?}: {e}");
                std::process::exit(127);
            });
        std::process::exit(status.code().unwrap_or(1));
    }

    if game_args.is_empty() {
        let status = Command::new("/bin/bash")
            .arg(&script)
            .arg("--")
            .arg("--fb-proof=fps:20")
            .stdin(Stdio::null())
            .status()
            .unwrap_or_else(|e| {
                eprintln!("bash-O4: failed to run {script:?}: {e}");
                std::process::exit(127);
            });
        std::process::exit(status.code().unwrap_or(1));
    }

    let status = Command::new("/bin/bash")
        .arg(&script)
        .args(game_args)
        .stdin(Stdio::null())
        .status()
        .unwrap_or_else(|e| {
            eprintln!("bash-O4: failed to run {script:?}: {e}");
            std::process::exit(127);
        });
    std::process::exit(status.code().unwrap_or(1));
}
