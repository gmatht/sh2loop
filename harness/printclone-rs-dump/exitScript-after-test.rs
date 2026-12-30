fn __sh_capture_rc_argv(argv: &[&str]) -> String {
    if argv.is_empty() { String::new()} else {
    let mut c = std::process::Command::new(argv[0]);
    c.args(&argv[1..]);
    c.stdout(std::process::Stdio::piped());
    c.spawn().map_or(String::new(), |mut ch| ch.wait_with_output().map_or(String::new(), |o| String::from_utf8_lossy(&o.stdout).trim_end_matches('\n').to_string())) }
}

fn main() -> std::process::ExitCode {
    let __sh2_tc0_: String;
    __sh2_tc0_ = __sh_capture_rc_argv(&["apt-cache", "search", "^libssl"]);
    if !(__sh2_tc0_.clone().is_empty()) {
        let _ = {let mut c = std::process::Command::new((&["exitScript", "1"])[0]);
        c.args(&(&["exitScript", "1"])[1..]);
        let _ = std::io::Write::flush(&mut std::io::stdout());
        (c).spawn().map_or(1, |mut ch| ch.wait().map_or(1, |s| s.code().unwrap_or(1)))}; 
    } else {
    }
    print!("parsed OK\n");
    std::process::ExitCode::SUCCESS
}
