#![allow(non_upper_case_globals)]
use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};
use std::cell::RefCell;
use std::collections::BTreeMap;

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

static __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);

thread_local! {
static __SHV_arr: RefCell<Vec<String>> = const { RefCell::new(Vec::new()) };
static __SHV_k: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_map: RefCell<BTreeMap<String, String>> = const { RefCell::new(BTreeMap::new()) };
static __SHV_x: RefCell<String> = const { RefCell::new(String::new()) };
}

fn __sh_print_words(ws: &[Vec<String>], nl: bool) {
    if __SH_ARITH_WORD_FAIL.swap(false, Ordering::Relaxed) { return; }
    let mut s = ws.iter().flatten().map(String::as_str).collect::<Vec<_>>().join(" ");
    if nl { s.push('\n'); }
    __sh_sink(s.as_bytes());
}

fn __sh_sink(b: &[u8]) {
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn __sh_native_sort(neg: bool, input: Option<&[u8]>, file: &str) -> (Vec<u8>, i32) {
    let data: Vec<u8> = match input { Some(b) => b.to_vec(), None => match std::fs::read(file) { Ok(b) => b, Err(e) => { let es = e.to_string(); eprint!("sort: cannot read: {}: {}\n", file, es.split(" (os error").next().unwrap_or(&es)); return (Vec::new(), 2); } } };
    let mut lines: Vec<&[u8]> = data.split(|&b| b == b'\n').collect();
    if let Some(l) = lines.last() { if l.is_empty() { lines.pop(); } }
    if neg {
        let key = |l: &[u8]| -> f64 { let mut i = 0; while i < l.len() && (l[i] == b' ' || l[i] == b'\t') { i += 1; } let st = i; if i < l.len() && l[i] == b'-' { i += 1; } while i < l.len() && l[i].is_ascii_digit() { i += 1; } if i < l.len() && l[i] == b'.' { i += 1; while i < l.len() && l[i].is_ascii_digit() { i += 1; } } std::str::from_utf8(&l[st..i]).ok().and_then(|t| t.parse::<f64>().ok()).unwrap_or(0.0) };
        lines.sort_by(|x, y| key(x).partial_cmp(&key(y)).unwrap_or(std::cmp::Ordering::Equal).then_with(|| x.cmp(y)));
    } else { lines.sort(); }
    let mut out = Vec::new(); for l in lines { out.extend_from_slice(l); out.push(b'\n'); } (out, 0)
}

fn main() -> std::process::ExitCode {
    print!("== Indexed arrays ==\n");
    shv!(__SHV_arr, |v| *v.borrow_mut() = vec!["one".to_string(), "two".to_string(), "three".to_string()]);
    println!("{}", { let __sh_idx = 1; let __sh_num = shv!(__SHV_arr, |v| v.borrow().len()) as i64; let __sh_pos = if __sh_idx < 0 { __sh_num + __sh_idx } else { __sh_idx }; if __sh_pos >= 0 && __sh_pos < __sh_num { shv!(__SHV_arr, |v| v.borrow()[__sh_pos as usize].clone()) } else { String::new() } });
    println!("{}", shv!(__SHV_arr, |v| v.borrow().len() as i64));
    let __sh_items0 = shv!(__SHV_arr, |v| v.borrow().clone());
    let mut __sh_index1: usize = 0;
    loop {
    if !(__sh_index1 < __sh_items0.len()) { break; }
        shv!(__SHV_x, |v| *v.borrow_mut() = __sh_items0[__sh_index1].clone());
        print!("{} ", shv!(__SHV_x, |v| v.borrow().clone()));
    __sh_index1 += 1;
    }
    println!();
    print!("== Associative arrays ==\n");
    shv!(__SHV_map, |v| { v.borrow_mut().insert("foo".to_string(), "bar".to_string()); });
    shv!(__SHV_map, |v| { v.borrow_mut().insert("answer".to_string(), "42".to_string()); });
    shv!(__SHV_map, |v| { v.borrow_mut().insert("two".to_string(), "1 + 1".to_string()); });
    println!("{}", shv!(__SHV_map, |v| v.borrow().get("foo").cloned().unwrap_or_default()));
    println!("{}", shv!(__SHV_map, |v| v.borrow().get("answer").cloned().unwrap_or_default()));
    let mut __sh_pbuf2: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let __sh_items4 = shv!(__SHV_map, |v| v.borrow().keys().cloned().collect::<Vec<String>>());
    let mut __sh_index5: usize = 0;
    loop {
    if !(__sh_index5 < __sh_items4.len()) { break; }
        shv!(__SHV_k, |v| *v.borrow_mut() = __sh_items4[__sh_index5].clone());
        __sh_print_words(&[vec![format!("{} => {}", shv!(__SHV_k, |v| v.borrow().clone()), shv!(__SHV_map, |v| v.borrow().get(&shv!(__SHV_k, |v| v.borrow().clone())).cloned().unwrap_or_default()))]], true);
    __sh_index5 += 1;
    }
    __sh_pbuf2 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    std::process::ExitCode::from(({ let __sh_nb = __sh_native_sort(false, Some(&__sh_pbuf2), ""); __sh_sink(&__sh_nb.0); __sh_nb.1 }) as u8)
}
