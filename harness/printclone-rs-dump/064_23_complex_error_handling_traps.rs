use std::sync::Mutex;


fn __sh_spawn(cmd: &str) -> i32 {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]);
    let _ = std::io::Write::flush(&mut std::io::stdout()); (c).spawn().map_or(1, |mut ch| ch.wait().map_or(1, |s| s.code().unwrap_or(1)))
}

fn main() -> std::process::ExitCode {
    let __SH_TRAPS: Mutex<Vec<String>> = Mutex::new(Vec::new());
    __SH_TRAPS.lock().unwrap().push("echo \"Cleaning up...\"; rm -f /tmp/064_23_temp_*".to_string());
    print!("Traps set up\n");
    let __sh_final = (0);
    {let hs = std::mem::take(&mut *__SH_TRAPS.lock().unwrap()); for h in hs { let _ = __sh_spawn(&h); }};
    std::process::ExitCode::from(__sh_final as u8)
}
