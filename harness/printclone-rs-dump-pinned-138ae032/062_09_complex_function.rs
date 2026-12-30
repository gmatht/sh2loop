#![allow(non_upper_case_globals)]
use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};
use std::cell::{Cell, RefCell};


static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

static __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);

thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
static __SHV_param1: RefCell<String> = const { RefCell::new(String::new()) };
}

fn __sh_print_words(ws: &[Vec<String>], nl: bool) {
    if __SH_ARITH_WORD_FAIL.swap(false, Ordering::Relaxed) { return; }
    let mut s = ws.iter().flatten().map(String::as_str).collect::<Vec<_>>().join(" ");
    if nl { s.push('\n'); }
    __sh_sink(s.as_bytes());
}

fn __sh_split_words(s: &str) -> Vec<String> {
    s.split(|c: char| c == ' ' || c == '\t' || c == '\n').filter(|w| !w.is_empty()).map(str::to_string).collect()
}

fn __sh_sink(b: &[u8]) {
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

fn __sh_native_sed(pat: &str, rep: &str, glob: bool, input: Option<&[u8]>, file: &str) -> (Vec<u8>, i32) {
    let data: Vec<u8> = match input { Some(b) => b.to_vec(), None => match std::fs::read(file) { Ok(b) => b, Err(e) => { let es = e.to_string(); eprint!("sed: can't read {}: {}\n", file, es.split(" (os error").next().unwrap_or(&es)); return (Vec::new(), 2); } } };
    let p = pat.as_bytes(); if p.is_empty() { return (data, 0); } let mut out: Vec<u8> = Vec::new();
    for seg in data.split_inclusive(|&b| b == b'\n') {
        let (line, nl) = if seg.last() == Some(&b'\n') { (&seg[..seg.len() - 1], true) } else { (seg, false) };
        let mut i = 0; let mut done = false;
        while i + p.len() <= line.len() { if !done && &line[i..i + p.len()] == p { out.extend_from_slice(rep.as_bytes()); i += p.len(); done = !glob; } else { out.push(line[i]); i += 1; } }
        out.extend_from_slice(&line[i..]); if nl { out.push(b'\n'); }
    }
    (out, 0)
}

fn main() -> std::process::ExitCode {
    complex_function("test\"quote".to_string(), "second_param".to_string(), "third\"param".to_string());
    std::process::ExitCode::from(__SH_RC.get() as u8)
}

#[allow(dead_code)]
fn complex_function(p0: String, p1: String, p2: String) {
    let __sh_loc_param1: std::cell::RefCell<Option<String>> = std::cell::RefCell::new(None);
    shv!(__SHV_param1, |v| *v.borrow_mut() = p0.clone());
    let param2 = { let __sh_value = p1.clone(); if __sh_value.is_empty() { "default".to_string() } else { __sh_value.to_string() } };
    let param3 = p2.clone().replace("\"", "\\\"");
    __sh_print_words(&[vec![format!("Param1: {}", shv!(__SHV_param1, |v| v.borrow().clone()))]], true);
    __sh_print_words(&[vec![format!("Param2: {}", param2)]], true);
    __sh_print_words(&[vec![format!("Param3: {}", param3)]], true);
    __SH_RC.set(0);
    let result = __sh_split_words(&{
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf2: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_print_words(&[vec![shv!(__SHV_param1, |v| v.borrow().clone())]], true);
    __SH_RC.set(0);
    __sh_pbuf2 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    __SH_RC.set({ let __sh_nb = __sh_native_sed("old", "new", true, Some(&__sh_pbuf2), ""); __sh_sink(&__sh_nb.0); __sh_nb.1 });
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
}).join(" ");
    __sh_print_words(&[vec![format!("Result: {}", result)]], true);
    __SH_RC.set(0);
    if let Some(__sh_loc) = __sh_loc_param1.take() { shv!(__SHV_param1, |v| *v.borrow_mut() = __sh_loc); }
}
