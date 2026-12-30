use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};
use std::cell::Cell;

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);
thread_local! { static __SH_OUTFILE_TL: std::cell::RefCell<Option<std::fs::File>> = const { std::cell::RefCell::new(None) }; }

fn __sh_sink(b: &[u8]) {
    if __SH_OUTFILE_TL.with(|v| v.borrow_mut().as_mut().is_some_and(|f| { let _ = std::io::Write::write_all(f, b); true })) { return; }
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

fn main() -> std::process::ExitCode {
    let __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);
    {
        let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create("/tmp/echo_hashbang_continuation_output.sh").unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
        {if !__SH_ARITH_WORD_FAIL.swap(false, Ordering::Relaxed){__sh_sink((format!("#!/bin/sh\nexec '{}' --flag \"$@\"", {
    let __cap_oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
        
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
        
        
    __sh_sink("test\n".as_bytes());
        
        
        
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
        
    *__SH_OUT.lock().unwrap() = __sh_savedout;
        
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __cap_oldout);
        
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
        
    while __sh_str.ends_with('\n') { __sh_str.pop();
        }
    __sh_str

        })).as_bytes());
        __sh_sink(b"\n");
        }};
        
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
    }
    std::process::ExitCode::from(0 as u8)
}
