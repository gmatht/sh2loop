fn __sh_q(s: &str) -> String { format!("'{}'", s.replace('\'', "'\\''")) }

fn __sh_exec_child(mut c: std::process::Command, input: Option<&[u8]>) -> i32 {
    use std::io::Write;
    use std::process::Stdio;
    let _ = std::io::stdout().flush();
    if input.is_some() { c.stdin(Stdio::piped()); }
    let Ok(mut ch) = c.spawn() else { return 1 };
    if let (Some(d), Some(mut si)) = (input, ch.stdin.take()) { let _ = si.write_all(d); }
    ch.wait().map_or(1, |s| s.code().unwrap_or(1))
}

fn __sh_spawn(cmd: &str, input: Option<&[u8]>) -> i32 {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]);
    __sh_exec_child(c, input)
}

fn main() -> std::process::ExitCode {
    let __sh_pbuf0: Vec<u8> = Vec::new();
    let _ = __sh_spawn(&format!("{}|{}", format!("{}|{}", format!("{}|{}", "'grep' '-v' '^#' '/etc/passwd'", "'cut' '-d' ':' '-f' '1,3'"), "'sort' '-t' ':' '-k' '2' '-n'"), format!("{} 2> {}", format!("{} > {}", "'head' '-5'", __sh_q("users.txt")), __sh_q("errors.log"))),Some(&__sh_pbuf0)); 
    print!("Pipeline completed\n");
    println!("done: {}", (0));
    std::process::ExitCode::SUCCESS
}
