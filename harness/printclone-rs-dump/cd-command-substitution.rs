use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

fn __sh_sink(b: &[u8]) {
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); }
}

fn main() -> std::process::ExitCode {
    let __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);
    #[allow(non_snake_case)] let DIR = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    { let __sh_buf = { let __sh_res = std::env::set_current_dir("/some/dir"); __sh_res.is_ok() };  if __sh_buf {
        {if !__SH_ARITH_WORD_FAIL.swap(false, Ordering::Relaxed){__sh_sink((std::env::current_dir().map(|p| p.display().to_string()).unwrap_or_default()).as_bytes());
        __sh_sink(b"\n");
        }};
    }
    }
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("{}", DIR);
    std::process::ExitCode::SUCCESS
}
