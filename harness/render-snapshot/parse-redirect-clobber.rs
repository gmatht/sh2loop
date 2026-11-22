use std::sync::atomic::Ordering;

static __SH_RC: std::sync::atomic::AtomicI32 = std::sync::atomic::AtomicI32::new(0);

static __SH_OUT: std::sync::Mutex<Option<Vec<u8>>> = std::sync::Mutex::new(None);
thread_local! { static __SH_OUTFILE_TL: std::cell::RefCell<Option<std::fs::File>> = const { std::cell::RefCell::new(None) }; }
static __SH_STDIN: std::sync::Mutex<Option<Box<dyn std::io::Read + Send>>> = std::sync::Mutex::new(None);

static __SH_ARITH_WORD_FAIL: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

thread_local! { #[allow(non_upper_case_globals)] static __SHV_tmpf: std::cell::RefCell<String> = const { std::cell::RefCell::new(String::new()) }; }

fn __sh_print_words(ws: &[Vec<String>], nl: bool, _esc: bool) {
    if __SH_ARITH_WORD_FAIL.swap(false, Ordering::Relaxed) { return; }
    let mut s = ws.iter().flatten().map(String::as_str).collect::<Vec<_>>().join(" ");
    if nl { s.push('\n'); }
    __sh_sink(s.as_bytes());
}

fn __sh_puts(s: &str) {
    __sh_sink(s.as_bytes());
}

fn __sh_sink(b: &[u8]) {
    let mut used = false;
    __SH_OUTFILE_TL.with(|v| { if let Some(f) = v.borrow_mut().as_mut() { let _ = std::io::Write::write_all(f, b); used = true; } });
    if used { return; }
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    __SHV_tmpf.with(|v| *v.borrow_mut() = { let __sh_ch = {
        let __tmpl: &str = "/tmp/clobber_test.XXXXXX";
        let __sh_text = if __tmpl.is_empty() {
            let __sh_tmpdir = std::env::var("TMPDIR").ok().filter(|__sh_tmpdir| !__sh_tmpdir.is_empty()).unwrap_or_else(|| "/tmp".to_string());
            format!("{}/tmp.XXXXXXXXXX", __sh_tmpdir.trim_end_matches('/'))
        } else {
            __tmpl.to_string()
        };
        let __base = __sh_text.trim_end_matches('X').to_string();
        let __sh_suffix = { let __sh_num = __sh_text.len() - __base.len(); if __sh_num == 0 { 10 } else { __sh_num } };
        let __sh_alphabet: &[u8] = b"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";
        '__sh_mkloop: {
            for __sh_num in 0..100000u64 {
                let __seed = (std::process::id() as u64).wrapping_mul(1_000_003)
                    ^ __sh_num.wrapping_mul(7_919)
                    ^ std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|__sh_clock| __sh_clock.subsec_nanos() as u64).unwrap_or(0);
                let mut __sh_state = __seed | 1;
                let mut __sh_path = __base.clone();
                for _ in 0..__sh_suffix { __sh_path.push(__sh_alphabet[(__sh_state % 62) as usize] as char); __sh_state /= 62; }
                let __sh_ok = if false { std::fs::create_dir(&__sh_path).is_ok() } else { std::fs::OpenOptions::new().write(true).create_new(true).open(&__sh_path).is_ok() };
                if __sh_ok { break '__sh_mkloop __sh_path; }
            }
            String::new()
        }
    }; __SH_RC.store(if __sh_ch.is_empty() { 1 } else { 0 }, Ordering::Relaxed); __sh_ch });
    {
        __SH_RC.store(0, Ordering::Relaxed);
    }
    __sh_print_words(&[vec![format!("clobber file exists={}\n", {
    let __cap_oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().take();
    *__SH_OUT.lock().unwrap() = Some(Vec::new());
    let __cap_oldin = __SH_STDIN.lock().unwrap().take();
    { let __sh_buf = std::path::Path::new(&__SHV_tmpf.with(|v| v.borrow().clone())).is_file() && {
__sh_puts("yes\n");
__SH_RC.store(0, Ordering::Relaxed);
__SH_RC.load(Ordering::Relaxed) == 0
}; __SH_RC.store(if __sh_buf { 0 } else { 1 }, Ordering::Relaxed); if !__sh_buf {
        __sh_puts("no\n");
        __SH_RC.store(0, Ordering::Relaxed);
    }
    }
    *__SH_STDIN.lock().unwrap() = __cap_oldin;
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __cap_oldout);
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
})]], false, false);
    __SH_RC.store(0, Ordering::Relaxed);
    {
        let mut __sh_status: i32 = 0;
        let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
            std::io::ErrorKind::NotFound => "No such file or directory".to_string(),
            std::io::ErrorKind::PermissionDenied => "Permission denied".to_string(),
            std::io::ErrorKind::AlreadyExists => "File exists".to_string(),
            std::io::ErrorKind::IsADirectory => "Is a directory".to_string(),
            std::io::ErrorKind::NotADirectory => "Not a directory".to_string(),
            _ => format!("{}", __e) } };
        for __sh_path in &vec![__SHV_tmpf.with(|v| v.borrow().clone())] {
            match std::fs::symlink_metadata(__sh_path) {
                Ok(__sh_mapped) => {
            if __sh_mapped.is_dir() {
                eprintln!("rm: cannot remove '{}': Is a directory", __sh_path);
                __sh_status = 1;
                continue;
            }
            let __sh_res = std::fs::remove_file(__sh_path);
                    if let Err(__sh_err) = __sh_res {
                        if __sh_err.kind() == std::io::ErrorKind::NotFound { /* -f: a missing path is not an error */ } else {
                            eprintln!("rm: cannot remove '{}': {}", __sh_path, err_text(&__sh_err));
                            __sh_status = 1;
                        }
                    }
                }
                Err(__sh_err) => {
                        if __sh_err.kind() == std::io::ErrorKind::NotFound { /* -f: a missing path is not an error */ } else {
                            eprintln!("rm: cannot remove '{}': {}", __sh_path, err_text(&__sh_err));
                            __sh_status = 1;
                        }
                }
            }
        }
        __SH_RC.store(__sh_status, Ordering::Relaxed);
    }
    std::process::ExitCode::from(__SH_RC.load(Ordering::Relaxed) as u8)
}