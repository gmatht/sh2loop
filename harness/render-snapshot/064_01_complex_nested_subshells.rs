use std::sync::atomic::Ordering;

static __SH_RC: std::sync::atomic::AtomicI32 = std::sync::atomic::AtomicI32::new(0);

static __SH_OUT: std::sync::Mutex<Option<Vec<u8>>> = std::sync::Mutex::new(None);
thread_local! { static __SH_OUTFILE_TL: std::cell::RefCell<Option<std::fs::File>> = const { std::cell::RefCell::new(None) }; }
static __SH_STDIN: std::sync::Mutex<Option<Box<dyn std::io::Read + Send>>> = std::sync::Mutex::new(None);
static __SH_STDIN_PATH: std::sync::Mutex<Option<std::path::PathBuf>> = std::sync::Mutex::new(None);

static __SH_PIPESTATUS: std::sync::Mutex<Vec<i32>> = std::sync::Mutex::new(Vec::new());

thread_local! { #[allow(non_upper_case_globals)] static __SHV___ps_tmp0: std::cell::RefCell<String> = const { std::cell::RefCell::new(String::new()) }; }
thread_local! { #[allow(non_upper_case_globals)] static __SHV___ps_tmp1: std::cell::RefCell<String> = const { std::cell::RefCell::new(String::new()) }; }
thread_local! { #[allow(non_upper_case_globals)] static __SHV___ps_tmp2: std::cell::RefCell<String> = const { std::cell::RefCell::new(String::new()) }; }
thread_local! { #[allow(non_upper_case_globals)] static __SHV___ps_tmp3: std::cell::RefCell<String> = const { std::cell::RefCell::new(String::new()) }; }

fn __sh_q(s: &str) -> String {
    let mut o = String::with_capacity(s.len() + 8);
    o.push('\'');
    for c in s.chars() {
        if c == '\'' { o.push_str("'\\''"); } else { o.push(c); }
    }
    o.push('\'');
    o
}

fn __sh_wq(ws: &[String]) -> String {
    ws.iter().map(|w| __sh_q(w)).collect::<Vec<_>>().join(" ")
}

fn __sh_spawn(cmd: &str, input: Option<&[u8]>) -> i32 {
    let mut input = input.map(|d| d.to_vec());
    let stdin_path = __SH_STDIN_PATH.lock().unwrap().clone();
    if input.is_none() && stdin_path.is_none() {
        if let Some(mut r) = __SH_STDIN.lock().unwrap().take() {
            let mut d = Vec::new();
            let _ = std::io::Read::read_to_end(&mut r, &mut d);
            input = Some(d);
        }
    }
    let want_out = __SH_OUT.lock().unwrap().is_some() || __SH_OUTFILE_TL.with(|v| v.borrow().is_some());
    let mut c = std::process::Command::new("bash");
    c.arg("-c").arg(cmd);
    if !want_out {
        let _ = std::io::Write::flush(&mut std::io::stdout());
    }
    if want_out { c.stdout(std::process::Stdio::piped()); }
    if input.is_none() {
        if let Some(p) = &stdin_path {
            if let Ok(f) = std::fs::File::open(p) {
                c.stdin(std::process::Stdio::from(f));
            }
        }
    }
    if input.is_some() { c.stdin(std::process::Stdio::piped()); }
    let mut ch = match c.spawn() { Ok(x) => x, Err(_) => return 1 };
    if let Some(data) = input {
        if let Some(mut si) = ch.stdin.take() { let _ = std::io::Write::write_all(&mut si, &data); }
    }
    let mut out = Vec::new();
    if let Some(mut so) = ch.stdout.take() {
        let _ = std::io::Read::read_to_end(&mut so, &mut out);
    }
    let rc = ch.wait().map(|s| s.code().unwrap_or(1)).unwrap_or(1);
    if !out.is_empty() { __sh_sink(&out); }
    rc
}

fn __sh_run(cmd: &str) -> i32 {
    __sh_spawn(cmd, None)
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
    __SHV___ps_tmp1.with(|v| *v.borrow_mut() = { let __sh_ch = {
        let __tmpl: &str = "";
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
        let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create(&__SHV___ps_tmp1.with(|v| v.borrow().clone())).unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
        __SHV___ps_tmp0.with(|v| *v.borrow_mut() = { let __sh_ch = {
            let __tmpl: &str = "";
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
            let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
            __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create(&__SHV___ps_tmp0.with(|v| v.borrow().clone())).unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
            let mut __sh_pbuf0: Vec<u8> = Vec::new();
            __SH_PIPESTATUS.lock().unwrap().clear();
            __SH_RC.store(__sh_spawn(&format!("{} | {}", "'grep' '-v' '^#' '/etc/passwd'".to_string(), "'cut' '-d' ':' '-f' '1'".to_string()), Some(&__sh_pbuf0)), Ordering::Relaxed);
            __SH_PIPESTATUS.lock().unwrap().push(__SH_RC.load(Ordering::Relaxed));
            __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
        }
        __SH_RC.store(__sh_run(&__sh_wq(&vec!["sort".to_string(), __SHV___ps_tmp0.with(|v| v.borrow().clone())])), Ordering::Relaxed);
        let __ps_saved_rc = __SH_RC.load(Ordering::Relaxed);
        {
            let mut __sh_status: i32 = 0;
            let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
                std::io::ErrorKind::NotFound => "No such file or directory".to_string(),
                std::io::ErrorKind::PermissionDenied => "Permission denied".to_string(),
                std::io::ErrorKind::AlreadyExists => "File exists".to_string(),
                std::io::ErrorKind::IsADirectory => "Is a directory".to_string(),
                std::io::ErrorKind::NotADirectory => "Not a directory".to_string(),
                _ => format!("{}", __e) } };
            for __sh_path in &vec![__SHV___ps_tmp0.with(|v| v.borrow().clone())] {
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
        __SH_RC.store(__ps_saved_rc, Ordering::Relaxed);
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
    }
    __SHV___ps_tmp3.with(|v| *v.borrow_mut() = { let __sh_ch = {
        let __tmpl: &str = "";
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
        let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create(&__SHV___ps_tmp3.with(|v| v.borrow().clone())).unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
        __SHV___ps_tmp2.with(|v| *v.borrow_mut() = { let __sh_ch = {
            let __tmpl: &str = "";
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
            let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
            __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create(&__SHV___ps_tmp2.with(|v| v.borrow().clone())).unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
            let mut __sh_pbuf1: Vec<u8> = Vec::new();
            __SH_PIPESTATUS.lock().unwrap().clear();
            __SH_RC.store(__sh_spawn(&format!("{} | {}", "'grep' '-v' '^#' '/etc/group'".to_string(), "'cut' '-d' ':' '-f' '1'".to_string()), Some(&__sh_pbuf1)), Ordering::Relaxed);
            __SH_PIPESTATUS.lock().unwrap().push(__SH_RC.load(Ordering::Relaxed));
            __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
        }
        __SH_RC.store(__sh_run(&__sh_wq(&vec!["sort".to_string(), __SHV___ps_tmp2.with(|v| v.borrow().clone())])), Ordering::Relaxed);
        let __ps_saved_rc = __SH_RC.load(Ordering::Relaxed);
        {
            let mut __sh_status: i32 = 0;
            let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
                std::io::ErrorKind::NotFound => "No such file or directory".to_string(),
                std::io::ErrorKind::PermissionDenied => "Permission denied".to_string(),
                std::io::ErrorKind::AlreadyExists => "File exists".to_string(),
                std::io::ErrorKind::IsADirectory => "Is a directory".to_string(),
                std::io::ErrorKind::NotADirectory => "Not a directory".to_string(),
                _ => format!("{}", __e) } };
            for __sh_path in &vec![__SHV___ps_tmp2.with(|v| v.borrow().clone())] {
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
        __SH_RC.store(__ps_saved_rc, Ordering::Relaxed);
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
    }
    __SH_RC.store(__sh_run(&__sh_wq(&vec!["diff".to_string(), __SHV___ps_tmp1.with(|v| v.borrow().clone()), __SHV___ps_tmp3.with(|v| v.borrow().clone())])), Ordering::Relaxed);
    let __ps_saved_rc = __SH_RC.load(Ordering::Relaxed);
    {
        let mut __sh_status: i32 = 0;
        let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
            std::io::ErrorKind::NotFound => "No such file or directory".to_string(),
            std::io::ErrorKind::PermissionDenied => "Permission denied".to_string(),
            std::io::ErrorKind::AlreadyExists => "File exists".to_string(),
            std::io::ErrorKind::IsADirectory => "Is a directory".to_string(),
            std::io::ErrorKind::NotADirectory => "Not a directory".to_string(),
            _ => format!("{}", __e) } };
        for __sh_path in &vec![__SHV___ps_tmp1.with(|v| v.borrow().clone()), __SHV___ps_tmp3.with(|v| v.borrow().clone())] {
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
    __SH_RC.store(__ps_saved_rc, Ordering::Relaxed);
    println!("done: {}", __SH_RC.load(Ordering::Relaxed));
    __SH_RC.store(0, Ordering::Relaxed);
    std::process::ExitCode::SUCCESS
}