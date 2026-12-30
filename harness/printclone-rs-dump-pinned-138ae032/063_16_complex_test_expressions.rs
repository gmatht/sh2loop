fn __sh_capture_rc(cmd: &str) -> String {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]).stdout(std::process::Stdio::piped());
    c.spawn().map_or(String::new(), |mut ch| ch.wait_with_output().map_or(String::new(), |o| String::from_utf8_lossy(&o.stdout).trim_end_matches('\n').to_string()))
}

fn main() -> std::process::ExitCode {
    if ((!std::env::var("var").unwrap_or_default().is_empty()) && std::path::Path::new(&std::env::var("file").unwrap_or_default()).is_file()) || std::path::Path::new(&std::env::var("dir").unwrap_or_default()).is_dir() && __sh_capture_rc(&"wc -l < \"$file\"").trim().parse::<i64>().unwrap_or(0) > 10 {
        print!("Complex test passed\n");
    } else {
    }
    std::process::ExitCode::SUCCESS
}
