#![allow(non_upper_case_globals)]
use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};
use std::cell::{Cell, RefCell};
use std::collections::BTreeMap;


static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

static __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);

thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
static __SHV_info: RefCell<BTreeMap<String, String>> = const { RefCell::new(BTreeMap::new()) };
static __SHV_key: RefCell<String> = const { RefCell::new(String::new()) };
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
    if __SH_OUT.lock().unwrap().is_some() { c.stdout(Stdio::piped()); } else { let _ = std::io::stdout().flush(); }
    if input.is_some() { c.stdin(Stdio::piped()); }
    let Ok(mut ch) = c.spawn() else { return (Vec::new(), 1) };
    if let (Some(d), Some(mut si)) = (input, ch.stdin.take()) { let _ = si.write_all(d); }
    ch.wait_with_output().map_or((Vec::new(), 1), |o| (o.stdout, o.status.code().unwrap_or(1)))
}

fn __sh_capture_rc_argv(argv: &[&str]) -> String {
    if argv.is_empty() { String::new()} else {
    let mut c = std::process::Command::new(argv[0]);
    c.args(&argv[1..]);
    c.stdout(std::process::Stdio::piped());
    let (out, _) = __sh_exec_child(c, None);
    String::from_utf8_lossy(&out).trim_end_matches('\n').to_string() }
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

fn main() -> std::process::ExitCode {
    get_system_info();
    std::process::ExitCode::from(__SH_RC.get() as u8)
}

#[allow(dead_code)]
fn get_system_info() {
    let __sh_loc_info: std::cell::RefCell<Option<std::collections::BTreeMap<String, String>>> = std::cell::RefCell::new(None);
    shv!(__SHV_info, |v| { v.borrow_mut().insert("os".to_string(), __sh_capture_rc_argv(&["uname", "-s"])); });
    shv!(__SHV_info, |v| { v.borrow_mut().insert("arch".to_string(), __sh_capture_rc_argv(&["uname", "-m"])); });
    shv!(__SHV_info, |v| { v.borrow_mut().insert("hostname".to_string(), __sh_capture_rc_argv(&["hostname"])); });
    shv!(__SHV_info, |v| { v.borrow_mut().insert("user".to_string(), std::env::var("USER").unwrap_or_default()); });
    __SH_RC.set(0);
    let mut __sh_pbuf4: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let __sh_items6 = shv!(__SHV_info, |v| v.borrow().keys().cloned().collect::<Vec<String>>());
    let mut __sh_index7: usize = 0;
    loop {
    if !(__sh_index7 < __sh_items6.len()) { break; }
        shv!(__SHV_key, |v| *v.borrow_mut() = __sh_items6[__sh_index7].clone());
        __sh_print_words(&[vec![format!("info[{}]={}", shv!(__SHV_key, |v| v.borrow().clone()), shv!(__SHV_info, |v| v.borrow().get(&shv!(__SHV_key, |v| v.borrow().clone())).cloned().unwrap_or_default()))]], true);
        __SH_RC.set(0);
    __sh_index7 += 1;
    }
    __sh_pbuf4 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    __SH_RC.set(__sh_spawn_argv(&["sort"],Some(&__sh_pbuf4)));
    if let Some(__sh_loc) = __sh_loc_info.take() { shv!(__SHV_info, |v| *v.borrow_mut() = __sh_loc); }
}
