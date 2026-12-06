fn __sh_capture_rc(cmd: &str) -> (String, i32) {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]).stdout(std::process::Stdio::piped());
    let Ok(mut ch) = c.spawn() else { return (String::new(), 1) };
    let mut out = Vec::new();
    if let Some(mut so) = ch.stdout.take() { let _ = std::io::Read::read_to_end(&mut so, &mut out); }
    let rc = ch.wait().map_or(1, |s| s.code().unwrap_or(1));
    let s = String::from_utf8_lossy(&out).trim_end_matches('\n').to_string();
    (s, rc)
}

fn main() -> std::process::ExitCode {
    #[allow(non_snake_case)] let LIBSSL = { let (__sh_ch, __sh_res) = __sh_capture_rc(&format!("{} 2>&{}", "'dpkg-query' '-W' 'libssl1.0.?'", "1")); __sh_ch };
    println!("{}", LIBSSL.clone());
    std::process::ExitCode::SUCCESS
}
