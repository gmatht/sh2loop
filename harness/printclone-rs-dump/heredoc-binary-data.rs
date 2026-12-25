use std::cell::RefCell;

thread_local! {
static __SHV_INTERPRETER_UNDER_TEST: RefCell<String> = const { RefCell::new(String::new()) };
}

fn __sh_wq(ws: &[&str]) -> String {
    ws.iter().map(|w| (format!("'{}'", (w).replace('\'', "'\\''")))).collect::<Vec<_>>().join(" ")
}

fn __sh_exec_child(mut c: std::process::Command, input: Option<&[u8]>) -> i32 {
    use std::io::Write;
    use std::process::Stdio;
    let _ = std::io::stdout().flush();
    if input.is_some() { c.stdin(Stdio::piped()); }
    let Ok(mut ch) = c.spawn() else { return 1 };
    if let (Some(d), Some(mut si)) = (input, ch.stdin.take()) { let _ = si.write_all(d); }
    ch.wait().map_or(1, |s| s.code().unwrap_or(1))
}

fn __sh_capture_rc(cmd: &str) -> String {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]).stdout(std::process::Stdio::piped());
    c.spawn().map_or(String::new(), |mut ch| ch.wait_with_output().map_or(String::new(), |o| String::from_utf8_lossy(&o.stdout).trim_end_matches('\n').to_string()))
}

fn __sh_spawn(cmd: &str, input: Option<&[u8]>) -> i32 {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]);
    __sh_exec_child(c, input)
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    let __sh_arg = |i: usize| std::env::args().nth(i + 1).unwrap_or_default();
    shv!(__SHV_INTERPRETER_UNDER_TEST, |v| *v.borrow_mut() = __sh_capture_rc(&__sh_wq(&["command", "-v", &*({ let __sh_value = __sh_arg(0); if __sh_value.is_empty() { "python3".to_string() } else { __sh_value.to_string() } })])));
    if shv!(__SHV_INTERPRETER_UNDER_TEST, |v| v.borrow().clone()) == "" {
        print!("Interpreter must be the command line argument.\n");
        {}
        std::process::exit(4);
    } else {
    }
    std::process::ExitCode::from((__sh_spawn(&__sh_wq(&[&*(shv!(__SHV_INTERPRETER_UNDER_TEST, |v| v.borrow().clone())), "-E", "-"]),Some("print('Hello from embedded Python')\n".as_bytes()))) as u8)
}
