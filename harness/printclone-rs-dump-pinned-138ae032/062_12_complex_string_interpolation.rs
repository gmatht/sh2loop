fn __sh_capture_rc(cmd: &str) -> String {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]).stdout(std::process::Stdio::piped());
    c.spawn().map_or(String::new(), |mut ch| ch.wait_with_output().map_or(String::new(), |o| String::from_utf8_lossy(&o.stdout).trim_end_matches('\n').to_string()))
}

fn main() -> std::process::ExitCode {
    print!("Testing complex string interpolation...\n");
    let message = format!("Hello, {}! Your home is {}", { let __sh_value = std::env::var("USER").unwrap_or_default(); if __sh_value.is_empty() { format!("{}", __sh_capture_rc(&"whoami")) } else { __sh_value.to_string() } }, { let __sh_value = std::env::var("HOME").unwrap_or_default(); if __sh_value.is_empty() { format!("{}", __sh_capture_rc(&"echo ~")) } else { __sh_value.to_string() } });
    println!("{}", message);
    std::process::ExitCode::SUCCESS
}
