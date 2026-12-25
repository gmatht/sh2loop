#![allow(non_upper_case_globals)]
use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};
use std::cell::{Cell, RefCell};

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

static __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);

thread_local! {
static __SHV_i: Cell<i64> = const { Cell::new(0) };
static __SHV_n: Cell<i64> = const { Cell::new(0) };
static __SHV_sum: RefCell<String> = const { RefCell::new(String::new()) };
}

fn __sh_exec_child(mut c: std::process::Command, input: Option<&[u8]>) -> (Vec<u8>, i32) {
    use std::io::Write;
    use std::process::Stdio;
    if __SH_OUT.lock().unwrap().is_some() { c.stdout(Stdio::piped()); } else { let _ = std::io::stdout().flush(); }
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
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); }
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    let mut __sh_pbuf0: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("2+3\n".as_bytes());
    __sh_pbuf0 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    let _ = __sh_spawn("'bc'",Some(&__sh_pbuf0)); 
    let mut __sh_pbuf2: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("scale=2; 5/2\n".as_bytes());
    __sh_pbuf2 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    let _ = __sh_spawn("'bc'",Some(&__sh_pbuf2)); 
    let mut __sh_pbuf4: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("2^10\n".as_bytes());
    __sh_pbuf4 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    let _ = __sh_spawn("'bc'",Some(&__sh_pbuf4)); 
    let mut __sh_pbuf6: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("7 % 3\n".as_bytes());
    __sh_pbuf6 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    let _ = __sh_spawn("'bc'",Some(&__sh_pbuf6)); 
    let mut __sh_pbuf8: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("-2^2\n".as_bytes());
    __sh_pbuf8 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    let _ = __sh_spawn("'bc'",Some(&__sh_pbuf8)); 
    let mut __sh_pbuf10: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("0.5+0.25\n".as_bytes());
    __sh_pbuf10 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    let _ = __sh_spawn("'bc'",Some(&__sh_pbuf10)); 
    let mut __sh_pbuf12: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("sqrt(25)\n".as_bytes());
    __sh_pbuf12 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    let _ = __sh_spawn("'bc'",Some(&__sh_pbuf12)); 
    for __sh_w14 in [4, 9, 16, 25, 100] {
        shv!(__SHV_n, |v| v.set(__sh_w14));
        println!("sqrt({}) = {}", shv!(__SHV_n, |v| v.get()), {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf15: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    {if !__SH_ARITH_WORD_FAIL.swap(false, Ordering::Relaxed){__sh_sink((format!("sqrt({})", shv!(__SHV_n, |v| v.get()))).as_bytes());__sh_sink(b"\n");}};
        __sh_pbuf15 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    let _ = __sh_spawn("'bc'",Some(&__sh_pbuf15));
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
});
    }
    shv!(__SHV_sum, |v| *v.borrow_mut() = "0".to_string());
    for __sh_w17 in [1, 2, 3, 4, 5] {
        shv!(__SHV_i, |v| v.set(__sh_w17));
        shv!(__SHV_sum, |v| *v.borrow_mut() = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf18: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    {if !__SH_ARITH_WORD_FAIL.swap(false, Ordering::Relaxed){__sh_sink((format!("{} + {}", shv!(__SHV_sum, |v| v.borrow().clone()), shv!(__SHV_i, |v| v.get()))).as_bytes());
        __sh_sink(b"\n");
        }};
        __sh_pbuf18 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    let _ = __sh_spawn("'bc'",Some(&__sh_pbuf18));
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
});
    }
    println!("sum={}", shv!(__SHV_sum, |v| v.borrow().clone()));
    std::process::ExitCode::SUCCESS
}
