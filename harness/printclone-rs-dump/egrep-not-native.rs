fn main() -> std::process::ExitCode {
    let result = {if (&["egrep", "^pattern", "/dev/null"]).is_empty() { String::new()} else { let mut c = std::process::Command::new((&["egrep", "^pattern", "/dev/null"])[0]);
    c.args(&(&["egrep", "^pattern", "/dev/null"])[1..]);
    c.stdout(std::process::Stdio::piped());
    c.spawn().map_or(String::new(), |mut ch| ch.wait_with_output().map_or(String::new(), |o| String::from_utf8_lossy(&o.stdout).trim_end_matches('\n').to_string())) }};
    println!("{}", result);
    std::process::ExitCode::SUCCESS
}
