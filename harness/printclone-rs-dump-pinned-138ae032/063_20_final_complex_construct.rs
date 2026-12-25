#![allow(non_upper_case_globals)]
use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};
use std::cell::{Cell, RefCell};

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

static __SH_ARITH_ERR: AtomicBool = AtomicBool::new(false);
static __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);

thread_local! {
static __SHV___sh2_tc0_: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_array: RefCell<Vec<String>> = const { RefCell::new(Vec::new()) };
static __SHV_i: Cell<i64> = const { Cell::new(0) };
static __SHV_result: RefCell<Vec<String>> = const { RefCell::new(Vec::new()) };
}

fn __sh_q(s: &str) -> String { format!("'{}'", s.replace('\'', "'\\''")) }

fn __sh_exec_child(mut c: std::process::Command, input: Option<&[u8]>) -> (Vec<u8>, i32) {
    use std::io::Write;
    use std::process::Stdio;
    if __SH_OUT.lock().unwrap().is_some() { c.stdout(Stdio::piped()); } else { let _ = std::io::stdout().flush(); }
    if input.is_some() { c.stdin(Stdio::piped()); }
    let Ok(mut ch) = c.spawn() else { return (Vec::new(), 1) };
    if let (Some(d), Some(mut si)) = (input, ch.stdin.take()) { let _ = si.write_all(d); }
    ch.wait_with_output().map_or((Vec::new(), 1), |o| (o.stdout, o.status.code().unwrap_or(1)))
}

fn __sh_capture_rc(cmd: &str) -> String {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]).stdout(std::process::Stdio::piped());
    let (out, _) = __sh_exec_child(c, None);
    String::from_utf8_lossy(&out).trim_end_matches('\n').to_string()
}

fn __sh_spawn(cmd: &str, input: Option<&[u8]>) -> i32 {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]);
    let (out, rc) = __sh_exec_child(c, input);
    __sh_sink(&out);
    rc
}

fn __sh_regex(text: &str, pat: &str, flags: &str) -> Option<bool> {
    let pat = if flags.contains('i') { format!("(?i){pat}") } else { pat.to_string() };
    match regex::Regex::new(&pat) {
        Ok(re) => Some(re.is_match(text)),
        Err(_) => None,
    }
}

fn __sh_sink(b: &[u8]) {
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

fn __sh_num_of(s: &str) -> i64 {
    s.trim().parse::<i64>().unwrap_or(0)
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    let mut __sh_pbuf0: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let __sh_sv2 = shv!(__SHV___sh2_tc0_, |v| v.borrow().clone());
    let __sh_sv3 = shv!(__SHV_array, |v| v.borrow().clone());
    let __sh_sv4 = shv!(__SHV_i, |v| v.get());
    let __sh_sv5 = shv!(__SHV_result, |v| v.borrow().clone());
    shv!(__SHV___sh2_tc0_, |v| *v.borrow_mut() = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf6: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    {if !__SH_ARITH_WORD_FAIL.swap(false, Ordering::Relaxed){__sh_sink((std::env::var("var").unwrap_or_default()).as_bytes());__sh_sink(b"\n");}};
    __sh_pbuf6 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    let _ = {let mut c = std::process::Command::new((&["tr", "[:upper:]", "[:lower:]"])[0]);
    c.args(&(&["tr", "[:upper:]", "[:lower:]"])[1..]);
    let (out, rc) = __sh_exec_child(c, Some(&__sh_pbuf6));
    __sh_sink(&out);
    rc}; 
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
});
    if { let __sh_mapped = __sh_regex(&shv!(__SHV___sh2_tc0_, |v| v.borrow().clone()).to_string(), "^[a-z]+$", ""); match __sh_mapped { Some(__sh_mapped) => __sh_mapped, None => {  false } } } {
        let __sh_arith_value8 = { let __sh_value = 0; shv!(__SHV_i, |v| v.set(__sh_value)); __sh_value };
        let __sh_num9 = if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { 0 } else { __sh_arith_value8 };
        let _ = if __sh_num9 != 0 { 0 } else { 1 }; 
        let mut __sh_while_ran10 = false;
        let mut __sh_while_last11 = 0;
        while shv!(__SHV_i, |v| v.get()) < shv!(__SHV_array, |v| v.borrow().len() as i64) {
            __sh_while_ran10 = true;
            if __sh_num_of(&(shv!(__SHV_array, |v| v.borrow().get(shv!(__SHV_i, |v| v.get()) as usize).cloned().unwrap_or_default()))) > __sh_num_of(&std::env::var("threshold").unwrap_or_default()) && std::path::Path::new(&std::env::var("files[i]").unwrap_or_default()).is_file() {
                { let __sh_piece = (__sh_num_of(&(shv!(__SHV_result, |v| v.borrow().get(shv!(__SHV_i, |v| v.get()) as usize).cloned().unwrap_or_default()))) + __sh_num_of(&__sh_capture_rc(&"(wc -l < \"${files[i]}\")"))).to_string(); shv!(__SHV_result, |v| { let mut b = v.borrow_mut(); let i = shv!(__SHV_i, |v| v.get()) as usize; if b.len() <= i { b.resize(i + 1, String::new()); } b[i] = __sh_piece; }); }
                            } else {
                            }
            let __sh_arith_value12 = { let __sh_out = shv!(__SHV_i, |v| v.get()); shv!(__SHV_i, |v| v.set(shv!(__SHV_i, |v| v.get()) +1)); __sh_out };
            let __sh_num13 = if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { 0 } else { __sh_arith_value12 };
            __sh_while_last11 = (if __sh_num13 != 0 { 0 } else { 1 });
        }
        if !__sh_while_ran10 {  } else {  }
    } else {
    }
    shv!(__SHV___sh2_tc0_, |v| *v.borrow_mut() = __sh_sv2);
    shv!(__SHV_array, |v| *v.borrow_mut() = __sh_sv3);
    shv!(__SHV_i, |v| v.set(__sh_sv4));
    shv!(__SHV_result, |v| *v.borrow_mut() = __sh_sv5);
    __sh_pbuf0 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    std::process::ExitCode::from((__sh_spawn(&format!("{}|{}", "'sort' '-n'", format!("{} > {}", "'tail' '-n' '5'", __sh_q("final_result.txt"))),Some(&__sh_pbuf0))) as u8)
}
