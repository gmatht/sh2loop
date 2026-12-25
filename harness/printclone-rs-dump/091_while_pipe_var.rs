#![allow(non_upper_case_globals)]
use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};
use std::cell::{Cell, RefCell};

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);
static __SH_STDIN: Mutex<Option<Box<dyn std::io::Read + Send>>> = Mutex::new(None);
static __SH_STDIN_PATH: Mutex<Option<std::path::PathBuf>> = Mutex::new(None);

static __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);

thread_local! {
static __SHV_count: Cell<i64> = const { Cell::new(0) };
static __SHV_line: RefCell<String> = const { RefCell::new(String::new()) };
}

fn __sh_exec_child(mut c: std::process::Command, input: Option<&[u8]>) -> (Vec<u8>, i32) {
    use std::io::{Read, Write};
    use std::process::Stdio;
    let path = __SH_STDIN_PATH.lock().unwrap().clone();
    let mut data = input.map(<[u8]>::to_vec);
    if data.is_none() && path.is_none() {
        data = __SH_STDIN.lock().unwrap().take().map(|r| r.bytes().map_while(Result::ok).collect());
    }
    if __SH_OUT.lock().unwrap().is_some() { c.stdout(Stdio::piped()); } else { let _ = std::io::stdout().flush(); }
    if let (None, Some(p)) = (&data, &path) { if let Ok(f) = std::fs::File::open(p) { c.stdin(Stdio::from(f)); } }
    if data.is_some() { c.stdin(Stdio::piped()); }
    let Ok(mut ch) = c.spawn() else { return (Vec::new(), 1) };
    if let (Some(d), Some(mut si)) = (&data, ch.stdin.take()) { let _ = si.write_all(d); }
    ch.wait_with_output().map_or((Vec::new(), 1), |o| (o.stdout, o.status.code().unwrap_or(1)))
}

fn __sh_spawn_argv(argv: &[&str], input: Option<&[u8]>) -> i32 {
    if argv.is_empty() { return 0; }
    let mut c = std::process::Command::new(argv[0]);
    c.args(&argv[1..]);
    let (out, rc) = __sh_exec_child(c, input);
    __sh_sink(&out);
    rc
}

fn __sh_sink(b: &[u8]) {
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    shv!(__SHV_count, |v| v.set(0));
    let mut __sh_pbuf0: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    {
        let __oldin = __SH_STDIN.lock().unwrap().take();
        let __oldinp = __SH_STDIN_PATH.lock().unwrap().take();
        *__SH_STDIN.lock().unwrap() = Some(Box::new(std::fs::File::open("/etc/passwd").unwrap_or_else(|_| { let f = std::fs::File::open("/dev/null").unwrap(); f })));
        *__SH_STDIN_PATH.lock().unwrap() = Some(std::path::PathBuf::from("/etc/passwd"));
        let _ = {
let mut __sh_while_ran2 = false;
let mut __sh_while_last3 = 0;
while {
let (__sh_line, __sh_gotline) = {let mut br = std::io::BufReader::new(match __SH_STDIN.lock().unwrap().take() { Some(r) => r, None => Box::new(std::io::stdin()) });
let mut b: Vec<u8> = Vec::new();
use std::io::BufRead;
let n = br.read_until(b'\n', &mut b).unwrap_or(0);
*__SH_STDIN.lock().unwrap() = Some(Box::new(std::io::Cursor::new(br.buffer().to_vec())));
if b.last() == Some(&b'\n') { b.pop();
} (String::from_utf8_lossy(&b).to_string(), n > 0)};
let __sh_field: Vec<String> = vec![__sh_line.clone()];
shv!(__SHV_line, |v| *v.borrow_mut() = __sh_field.get(0).cloned().unwrap_or_default());
__sh_gotline
} {
    __sh_while_ran2 = true;
    shv!(__SHV_count, |v| v.set(shv!(__SHV_count, |v| v.get()) + 1));
        {if !__SH_ARITH_WORD_FAIL.swap(false, Ordering::Relaxed){__sh_sink((format!("{}: {}", shv!(__SHV_count, |v| v.get()), shv!(__SHV_line, |v| v.borrow().clone()))).as_bytes());
        __sh_sink(b"\n");
        }};
    __sh_while_last3 = (0);
}
if !__sh_while_ran2 {  } else {  }
};
        *__SH_STDIN.lock().unwrap() = __oldin;
        *__SH_STDIN_PATH.lock().unwrap() = __oldinp;
    }
    __sh_pbuf0 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    std::process::ExitCode::from((__sh_spawn_argv(&["head", "-3"],Some(&__sh_pbuf0))) as u8)
}
