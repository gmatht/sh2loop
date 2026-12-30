fn main() -> std::process::ExitCode {
    let x = {if (&["grep", "foo\\(bar", "/dev/null"]).is_empty() { String::new()} else { let mut c = std::process::Command::new((&["grep", "foo\\(bar", "/dev/null"])[0]);
    c.args(&(&["grep", "foo\\(bar", "/dev/null"])[1..]);
    c.stdout(std::process::Stdio::piped());
    c.spawn().map_or(String::new(), |mut ch| ch.wait_with_output().map_or(String::new(), |o| String::from_utf8_lossy(&o.stdout).trim_end_matches('\n').to_string())) }};
    print!("x=[{}]\n", x);
    std::process::ExitCode::SUCCESS
}
