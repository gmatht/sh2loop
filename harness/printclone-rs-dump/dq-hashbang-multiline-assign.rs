use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);
thread_local! { static __SH_OUTFILE_TL: std::cell::RefCell<Option<std::fs::File>> = const { std::cell::RefCell::new(None) }; }

fn __sh_capture_rc_argv(argv: &[&str]) -> (String, i32) {
    if argv.is_empty() { (String::new(), 0)} else {
    let mut c = std::process::Command::new(argv[0]);
    c.args(&argv[1..]);
    c.stdout(std::process::Stdio::piped());
    c.spawn().map_or((String::new(), 1), |mut ch| ch.wait_with_output().map_or((String::new(), 1), |o| (String::from_utf8_lossy(&o.stdout).trim_end_matches('\n').to_string(), o.status.code().unwrap_or(1)))) }
}
fn __sh_sink(b: &[u8]) {
    if __SH_OUTFILE_TL.with(|v| v.borrow_mut().as_mut().is_some_and(|f| { let _ = std::io::Write::write_all(f, b); true })) { return; }
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); }
}

fn main() -> std::process::ExitCode {
    let __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);
    let config = {
    let __cap_oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    {
        let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create("/tmp/config.sh").unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
        {if !__SH_ARITH_WORD_FAIL.swap(false, Ordering::Relaxed){__sh_sink((format!("#!/bin/sh\nexec '{}' --option \"$@\"", {
        let (__sh_ch, __sh_res) = __sh_capture_rc_argv(&["which", "cmd"]);
        __sh_ch 
        })).as_bytes());
        __sh_sink(b"\n");
        }};
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
    }
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __cap_oldout);
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    print!("config=[{}]\n", config);
    std::process::ExitCode::SUCCESS
}
