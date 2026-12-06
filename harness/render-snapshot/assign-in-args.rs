use std::sync::Mutex;

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

fn __sh_puts(s: &str) {
    __sh_sink(s.as_bytes());
}

fn __sh_exec_child(mut c: std::process::Command, input: Option<&[u8]>) -> (Vec<u8>, i32) {
    use std::io::{Read, Write};
    use std::process::Stdio;
    let data = input.map(<[u8]>::to_vec);
    if __SH_OUT.lock().unwrap().is_some() { c.stdout(Stdio::piped()); } else { let _ = std::io::stdout().flush(); }
    if data.is_some() { c.stdin(Stdio::piped()); }
    let Ok(mut ch) = c.spawn() else { return (Vec::new(), 1) };
    if let (Some(d), Some(mut si)) = (&data, ch.stdin.take()) { let _ = si.write_all(d); }
    let mut out = Vec::new();
    if let Some(mut so) = ch.stdout.take() { let _ = so.read_to_end(&mut out); }
    (out, ch.wait().map_or(1, |s| s.code().unwrap_or(1)))
}

fn __sh_spawn_argv(argv: &[&str], input: Option<&[u8]>) -> i32 {
    if argv.is_empty() { return 0; }
    let mut c = std::process::Command::new(argv[0]);
    c.args(&argv[1..]);
    let (out, rc) = __sh_exec_child(c, input);
    if !out.is_empty() { __sh_sink(&out); }
    rc
}

fn __sh_sink(b: &[u8]) {
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

fn main() -> std::process::ExitCode {
    { let __sh_buf = "foo" == "bar"; let _ = if __sh_buf { 0 } else { 1 }; __sh_buf };
    let mut __sh_pbuf0: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().take();
    *__SH_OUT.lock().unwrap() = Some(Vec::new());
    __sh_puts("a=b\n");
    __sh_pbuf0 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    println!("exit: {}", (__sh_spawn_argv(&["sed", "s/=/:/"], Some(&__sh_pbuf0))));
    std::process::ExitCode::SUCCESS
}
