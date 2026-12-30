#![allow(non_upper_case_globals)]
use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};
use std::cell::{Cell, RefCell};


static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

static __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);

thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
static __SHV___ps_tmp0: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV___ps_tmp1: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_d: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_file: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_files: RefCell<Vec<String>> = const { RefCell::new(Vec::new()) };
}

fn __sh_q(s: &str) -> String { format!("'{}'", s.replace('\'', "'\\''")) }

fn __sh_wq(ws: &[&str]) -> String {
    ws.iter().map(|w| __sh_q(w)).collect::<Vec<_>>().join(" ")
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

fn __sh_capture_rc(cmd: &str) -> String {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]).stdout(std::process::Stdio::piped());
    let (out, _) = __sh_exec_child(c, None);
    String::from_utf8_lossy(&out).trim_end_matches('\n').to_string()
}

fn __sh_spawn(cmd: &str, input: Option<&[u8]>) -> i32 {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]);
    let (out, rc) = __sh_exec_child(c, input);
    __sh_sink(&out);
    rc
}

fn __sh_split_words(s: &str) -> Vec<String> {
    s.split(|c: char| c == ' ' || c == '\t' || c == '\n').filter(|w| !w.is_empty()).map(str::to_string).collect()
}

fn __sh_glob(pat: &str) -> Vec<String> {
    fn gm(p: &[u8], t: &[u8]) -> bool { if p.is_empty() { return t.is_empty(); } match p[0] { b'*' => (0..=t.len()).any(|i| gm(&p[1..], &t[i..])), b'?' => !t.is_empty() && gm(&p[1..], &t[1..]), c => !t.is_empty() && t[0] == c && gm(&p[1..], &t[1..]) } }
    let (d, b) = match pat.rfind('/') { Some(i) => (&pat[..=i], &pat[i + 1..]), None => ("", pat) };
    let mut h: Vec<String> = std::fs::read_dir(if d.is_empty() { "." } else { d }).map(|r| r.flatten().filter_map(|e| { let n = e.file_name().to_string_lossy().into_owned(); ((!n.starts_with('.') || b.starts_with('.')) && gm(b.as_bytes(), n.as_bytes())).then(|| format!("{}{}", d, n)) }).collect()).unwrap_or_default();
    if h.is_empty() { return vec![pat.to_string()]; } h.sort(); h.dedup(); h
}

fn __sh_mktemp(dir: bool) -> String {
    let t = format!("{}/tmp.XXXXXX", std::env::temp_dir().display());
    let b = t.trim_end_matches('X'); let n = t.len() - b.len();
    for i in 0..100000u64 { let s = format!("{}{:0w$x}", b, (std::process::id() as u64 + i * 0x9E37) & ((1u64 << (4 * n.min(16))) - 1), w = n);
        if (if dir { std::fs::create_dir(&s) } else { std::fs::File::create_new(&s).map(|_| ()) }).is_ok() { return s; } }
    String::new()
}

fn __sh_sink(b: &[u8]) {
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    shv!(__SHV_d, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(true); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    { let __sh_buf = { let __sh_res = std::env::set_current_dir(shv!(__SHV_d, |v| v.borrow().clone())); __sh_res.is_ok() }; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if !__sh_buf {
        {}
        std::process::exit(1);
    }
    }
    print!("=== Complex Backtick Examples ===\n");
    let nested_result = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_print_words(&[vec![format!("Three wells: {}", "well\nwell\nwell")]], true);
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("Nested backticks: {}", nested_result);
    let count = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf0: Vec<u8> = Vec::new();
    let _ = __sh_spawn(&format!("{}|{}", "'ls' '-1'", "'wc' '-l'"),Some(&__sh_pbuf0)); 
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("File count: {}", count);
    if "root" == "root" {
        print!("Running as root\n");
    } else {
        print!("Not running as root\n");
    }
    print!("Running on macOS\n");
    get_file_size("000__01_file_directory_operations.sh".to_string());
    shv!(__SHV_files, |v| *v.borrow_mut() = __sh_split_words(&__sh_capture_rc(&format!("{} 2> {}", __sh_wq(&[vec!["ls".to_string()], vec!["-1".to_string()], __sh_glob("*.sh"), __sh_glob("examples/*.sh")].concat().iter().map(String::as_str).collect::<Vec<_>>()), __sh_q("/dev/null")))));
    println!("Shell scripts found: {}", (shv!(__SHV_files, |v| v.borrow().len() as i64)).to_string());
    let __sh_items1 = shv!(__SHV_files, |v| v.borrow().clone());
    let mut __sh_index2: usize = 0;
    loop {
    if !(__sh_index2 < __sh_items1.len()) { break; }
        shv!(__SHV_file, |v| *v.borrow_mut() = __sh_items1[__sh_index2].clone());
        println!("  - {}", shv!(__SHV_file, |v| v.borrow().clone()));
        __SH_RC.set(0);
    __sh_index2 += 1;
    }
    let _ = std::fs::write("file1.txt", "apple\nbanana\ncherry\n");
    let _ = std::fs::write("file2.txt", "banana\ncherry\ndate\n");
    let process_result = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    {
        shv!(__SHV___ps_tmp0, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(false); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
        let _ = __sh_spawn(&format!("{} > {}", "'sort' 'file1.txt'", __sh_q(&shv!(__SHV___ps_tmp0, |v| v.borrow().clone()))),None); 
        shv!(__SHV___ps_tmp1, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(false); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
        let _ = __sh_spawn(&format!("{} > {}", "'sort' 'file2.txt'", __sh_q(&shv!(__SHV___ps_tmp1, |v| v.borrow().clone()))),None); 
        if (__sh_spawn(&__sh_wq(&["comm", "-23", &*(shv!(__SHV___ps_tmp0, |v| v.borrow().clone())), &*(shv!(__SHV___ps_tmp1, |v| v.borrow().clone()))]),None)) == 0 {
            {
                let mut __sh_status: i32 = 0;
                let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
                    std::io::ErrorKind::NotFound => "No such file or directory".into(),
                    std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
                    std::io::ErrorKind::AlreadyExists => "File exists".into(),
                    std::io::ErrorKind::IsADirectory => "Is a directory".into(),
                    std::io::ErrorKind::NotADirectory => "Not a directory".into(),
                    _ => __e.to_string() } };
                for __sh_path in &vec![shv!(__SHV___ps_tmp0, |v| v.borrow().clone()), shv!(__SHV___ps_tmp1, |v| v.borrow().clone())] {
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
            }
        }
    }
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    print!("Process substitution result:\n");
    println!("{}", process_result);
    let here_string_result = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let _ = __sh_spawn("'tr' 'a-z' 'A-Z'",Some(format!("{}\n", "hello world").as_bytes())); 
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("Here string result: {}", here_string_result);
    let perl_result = __sh_capture_rc("'perl' '-e' 'print \"Hello from Perl\\n\"'");
    println!("Perl result: {}", perl_result);
    {
        let mut __sh_status: i32 = 0;
        let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
            std::io::ErrorKind::NotFound => "No such file or directory".into(),
            std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
            std::io::ErrorKind::AlreadyExists => "File exists".into(),
            std::io::ErrorKind::IsADirectory => "Is a directory".into(),
            std::io::ErrorKind::NotADirectory => "Not a directory".into(),
            _ => __e.to_string() } };
        for __sh_path in &vec!["file1.txt".to_string(), "file2.txt".to_string()] {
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
    }
    print!("=== Complex Backtick Examples Complete ===\n");
    { let __sh_res = std::env::set_current_dir("/"); let _ = if __sh_res.is_ok() { 0 } else { 1 }; };
    {
        let mut __sh_status: i32 = 0;
        let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
            std::io::ErrorKind::NotFound => "No such file or directory".into(),
            std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
            std::io::ErrorKind::AlreadyExists => "File exists".into(),
            std::io::ErrorKind::IsADirectory => "Is a directory".into(),
            std::io::ErrorKind::NotADirectory => "Not a directory".into(),
            _ => __e.to_string() } };
        for __sh_path in &vec![shv!(__SHV_d, |v| v.borrow().clone())] {
            match std::fs::symlink_metadata(__sh_path) {
                Ok(__sh_mapped) => {
            let __sh_res = if __sh_mapped.is_dir() {
                std::fs::remove_dir_all(__sh_path)
            } else {
                std::fs::remove_file(__sh_path)
            };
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
        __SH_RC.set(__sh_status);
    }
    std::process::ExitCode::from(__SH_RC.get() as u8)
}

#[allow(dead_code)]
fn get_file_size(p0: String) {
    let __sh_loc_file: std::cell::RefCell<Option<String>> = std::cell::RefCell::new(None);
    shv!(__SHV_file, |v| *v.borrow_mut() = format!("{}", p0.clone()));
    let size = __sh_split_words(&__sh_capture_rc(&format!("{} < {}", "'wc' '-c'", __sh_q(&shv!(__SHV_file, |v| v.borrow().clone()))))).join(" ");
    __sh_print_words(&[vec![format!("File {} has {} bytes", shv!(__SHV_file, |v| v.borrow().clone()), size)]], true);
    __SH_RC.set(0);
    if let Some(__sh_loc) = __sh_loc_file.take() { shv!(__SHV_file, |v| *v.borrow_mut() = __sh_loc); }
}
