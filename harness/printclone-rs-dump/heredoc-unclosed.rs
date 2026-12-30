use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};

thread_local! { static __SH_OUTFILE_TL: std::cell::RefCell<Option<std::fs::File>> = const { std::cell::RefCell::new(None) }; }

fn __sh_sink(b: &[u8]) {
    if __SH_OUTFILE_TL.with(|v| v.borrow_mut().as_mut().is_some_and(|f| { let _ = std::io::Write::write_all(f, b); true })) { return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

fn main() -> std::process::ExitCode {
    let __SH_STDIN: Mutex<Option<Box<dyn std::io::Read + Send>>> = Mutex::new(None);
    let __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);
    {
        let __oldin = __SH_STDIN.lock().unwrap().take();
        *__SH_STDIN.lock().unwrap() = Some(Box::new(std::io::Cursor::new("first line\nsecond line\n".to_string().into_bytes())));
        let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create("/dev/null").unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
        {if !__SH_ARITH_WORD_FAIL.swap(false, Ordering::Relaxed){__sh_sink(("test").as_bytes());__sh_sink(b"\n");}};
        *__SH_STDIN.lock().unwrap() = __oldin;
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
    }
    print!("after\n");
    println!("done: {}", (0));
    std::process::ExitCode::SUCCESS
}
