use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};
use std::cell::Cell;

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);
thread_local! { static __SH_OUTFILE_TL: std::cell::RefCell<Option<std::fs::File>> = const { std::cell::RefCell::new(None) }; }
static __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);

fn __sh_q(s: &str) -> String { format!("'{}'", s.replace('\'', "'\\''")) }
fn __sh_wq(ws: &[&str]) -> String {
    ws.iter().map(|w| __sh_q(w)).collect::<Vec<_>>().join(" ")
}
fn __sh_print_words(ws: &[Vec<String>], nl: bool) {
    if __SH_ARITH_WORD_FAIL.swap(false, Ordering::Relaxed) { return; }
    let mut s = ws.iter().flatten().map(String::as_str).collect::<Vec<_>>().join(" ");
    if nl { s.push('\n'); }
    __sh_sink(s.as_bytes());
}
fn __sh_exec_child(mut c: std::process::Command, input: Option<&[u8]>) -> (Vec<u8>, i32) {
    use std::io::Write;
    use std::process::Stdio;
    if __SH_OUT.lock().unwrap().is_some() || __SH_OUTFILE_TL.with(|v| v.borrow().is_some()) { c.stdout(Stdio::piped()); } else { let _ = std::io::stdout().flush(); }
    if input.is_some() { c.stdin(Stdio::piped()); }
    let Ok(mut ch) = c.spawn() else { return (Vec::new(), 1) };
    if let (Some(d), Some(mut si)) = (input, ch.stdin.take()) { let _ = si.write_all(d); }
    ch.wait_with_output().map_or((Vec::new(), 1), |o| (o.stdout, o.status.code().unwrap_or(1)))
}
fn __sh_spawn(cmd: &str, input: Option<&[u8]>) -> i32 {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]);
    let (out, rc) = __sh_exec_child(c, input);
    __sh_sink(&out);
    rc
}
fn __sh_sink(b: &[u8]) {
    if __SH_OUTFILE_TL.with(|v| v.borrow_mut().as_mut().is_some_and(|f| { let _ = std::io::Write::write_all(f, b); true })) { return; }
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

fn main() -> std::process::ExitCode {
    let __SH_RC: Cell<i32> = Cell::new(0);
    {
        let mut __sh_pbuf0: Vec<u8> = Vec::new();
        {
    let __sh_oldout1 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    {
        __SH_RC.set(__sh_spawn(&format!("{} > {}", __sh_wq(&["gzip", "-cdfq", "--", &*(std::env::var("file").unwrap_or_default())]), __sh_q("-")),None));
        {
            let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
            __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create("/dev/null").unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
            __sh_print_words(&[((&__SH_RC.get().to_string()).split(|c: char| c == ' ' || c == '\t' || c == '\n').filter(|w| !w.is_empty()).map(str::to_string).collect())], true);
            __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
        }
    }
    __sh_pbuf0 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout1);
}
        __SH_RC.set(__sh_spawn("'cat'",Some(&__sh_pbuf0)));
    }
    std::process::ExitCode::from(__SH_RC.get() as u8)
}
