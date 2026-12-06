fn __sh_q(s: &str) -> String { format!("'{}'", s.replace('\'', "'\\''")) }

fn __sh_exec_child(mut c: std::process::Command) -> i32 {
    use std::io::Write;
    let _ = std::io::stdout().flush();
    let Ok(mut ch) = c.spawn() else { return 1 };
    ch.wait().map_or(1, |s| s.code().unwrap_or(1))
}

fn __sh_spawn(cmd: &str) -> i32 {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]);
    __sh_exec_child(c)
}

fn main() -> std::process::ExitCode {
    let _ = __sh_spawn(&format!("{} > {}", "'zstd' '-dc' '/usr/lib/firmware/rp2.fw.zst'", __sh_q("/tmp/rp2.fw"))); 
    print!("Decompressed rp2 firmware\n");
    println!("exit: {}", (0));
    std::process::ExitCode::SUCCESS
}
