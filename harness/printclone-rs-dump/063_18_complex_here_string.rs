use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

fn __sh_sink(b: &[u8]) {
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); }
}

fn main() -> std::process::ExitCode {
    let __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);
    println!("{}", {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    {if !__SH_ARITH_WORD_FAIL.swap(false, Ordering::Relaxed){__sh_sink((format!("UPPER: {}", std::env::var("var").unwrap_or_default().to_uppercase())).as_bytes());
        __sh_sink(b"\n");
        }};
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
}.chars().map(|__sh_ch| match "ABCDEFGHIJKLMNOPQRSTUVWXYZ".chars().position(|__sh_from_ch| __sh_from_ch == __sh_ch) { Some(i) => "abcdefghijklmnopqrstuvwxyz".chars().nth(i.min(25)).unwrap_or(__sh_ch), None => __sh_ch }).collect::<String>());
    std::process::ExitCode::from(((0) as i32) as u8)
}
