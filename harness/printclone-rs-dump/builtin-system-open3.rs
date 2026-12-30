fn main() -> std::process::ExitCode {
    let hostname = {if (&["hostname"]).is_empty() { String::new()} else { let mut c = std::process::Command::new((&["hostname"])[0]);
    c.args(&(&["hostname"])[1..]);
    c.stdout(std::process::Stdio::piped());
    c.spawn().map_or(String::new(), |mut ch| ch.wait_with_output().map_or(String::new(), |o| String::from_utf8_lossy(&o.stdout).trim_end_matches('\n').to_string())) }};
    {
        let __sh_src = "file1".to_string();
        let __sh_dst = "file2".to_string();
        let __sh_target = if std::path::Path::new(&__sh_dst).is_dir() {
            let __sh_name = std::path::Path::new(&__sh_src).file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
            std::path::Path::new(&__sh_dst).join(__sh_name)
        } else {
            std::path::PathBuf::from(&__sh_dst)
        };
        if std::path::Path::new(&__sh_src).is_dir() {
        } else if let Err(_) = std::fs::copy(&__sh_src, &__sh_target) {
        } else {
        }
    }
    println!("Hostname: {}", hostname);
    std::process::ExitCode::SUCCESS
}
