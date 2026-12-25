use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};
use std::cell::Cell;

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

fn __sh_wq(ws: &[&str]) -> String {
    ws.iter().map(|w| (format!("'{}'", (w).replace('\'', "'\\''")))).collect::<Vec<_>>().join(" ")
}
fn __sh_exec_child(mut c: std::process::Command) -> (Vec<u8>, i32) {
    use std::io::Write;
    use std::process::Stdio;
    if __SH_OUT.lock().unwrap().is_some() { c.stdout(Stdio::piped()); } else { let _ = std::io::stdout().flush(); }
    let Ok(mut ch) = c.spawn() else { return (Vec::new(), 1) };
    ch.wait_with_output().map_or((Vec::new(), 1), |o| (o.stdout, o.status.code().unwrap_or(1)))
}
fn __sh_spawn(cmd: &str) -> i32 {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]);
    let (out, rc) = __sh_exec_child(c);
    __sh_sink(&out);
    rc
}
fn __sh_split_words(s: &str) -> Vec<String> {
    s.split(|c: char| c == ' ' || c == '\t' || c == '\n').filter(|w| !w.is_empty()).map(str::to_string).collect()
}
fn __sh_sink(b: &[u8]) {
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); }
}

fn main() -> std::process::ExitCode {
    let __SH_RC: Cell<i32> = Cell::new(0);
    let __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);
    __SH_RC.set(__sh_spawn(&__sh_wq(&[vec!["basename".to_string()], __sh_split_words(&{
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    {if !__SH_ARITH_WORD_FAIL.swap(false, Ordering::Relaxed){__sh_sink((std::env::current_dir().map(|p| p.display().to_string()).unwrap_or_default()).as_bytes());
        __sh_sink(b"\n");
        }};
    __SH_RC.set(0);
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
})].concat().iter().map(String::as_str).collect::<Vec<_>>())));
    println!("exit: {}", __SH_RC.get());
    std::process::ExitCode::SUCCESS
}
