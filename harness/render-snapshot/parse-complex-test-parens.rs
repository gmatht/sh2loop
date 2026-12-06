
use std::cell::Cell;
thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
}

fn __sh_exec_child(mut c: std::process::Command) -> i32 {
    use std::io::Write;
    let _ = std::io::stdout().flush();
    let Ok(mut ch) = c.spawn() else { return 1 };
    ch.wait().map_or(1, |s| s.code().unwrap_or(1))
}

fn __sh_capture_rc(cmd: &str) -> String {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]).stdout(std::process::Stdio::piped());
    let Ok(mut ch) = c.spawn() else { return String::new() };
    let mut out = Vec::new();
    if let Some(mut so) = ch.stdout.take() { let _ = std::io::Read::read_to_end(&mut so, &mut out); }
    let _ = ch.wait();
    let s = String::from_utf8_lossy(&out).trim_end_matches('\n').to_string();
    s
}

fn __sh_spawn(cmd: &str) -> i32 {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]);
    __sh_exec_child(c)
}

fn __sh_run(cmd: &str) -> i32 {
    __sh_spawn(cmd)
}

fn main() -> std::process::ExitCode {
    if (((!std::fs::symlink_metadata("/path").is_ok_and(|m| m.file_type().is_symlink())) && std::path::Path::new("/path").is_dir()) && std::path::Path::new("/path/file").is_file()) || (std::fs::symlink_metadata("/path").is_ok_and(|m| m.file_type().is_symlink()) && (__sh_capture_rc(&"readlink \"/path\"") == "target")) && { let __sh_res = __sh_run("'dpkg' '--compare-versions' '--' '1.0' 'le' '2.0'"); __SH_RC.set(__sh_res); __sh_res == 0 } {
        print!("complex condition met\n");
    } else {
        __SH_RC.set(0);
    }
    std::process::ExitCode::from(__SH_RC.get() as u8)
}
