#![allow(non_upper_case_globals)]
use std::sync::Mutex;
use std::cell::{Cell, RefCell};


static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
static __SHV_d: RefCell<String> = const { RefCell::new(String::new()) };
}

fn __sh_q(s: &str) -> String { format!("'{}'", s.replace('\'', "'\\''")) }

fn __sh_wq(ws: &[&str]) -> String {
    ws.iter().map(|w| __sh_q(w)).collect::<Vec<_>>().join(" ")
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

fn __sh_spawn(cmd: &str, input: Option<&[u8]>) -> i32 {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]);
    let (out, rc) = __sh_exec_child(c, input);
    __sh_sink(&out);
    rc
}

fn __sh_spawn_argv(argv: &[&str], input: Option<&[u8]>) -> i32 {
    if argv.is_empty() { return 0; }
    let mut c = std::process::Command::new(argv[0]);
    c.args(&argv[1..]);
    let (out, rc) = __sh_exec_child(c, input);
    __sh_sink(&out);
    rc
}

fn __sh_glob(pat: &str) -> Vec<String> {
    fn gm(p: &[u8], t: &[u8]) -> bool { if p.is_empty() { return t.is_empty(); } match p[0] { b'*' => (0..=t.len()).any(|i| gm(&p[1..], &t[i..])), b'?' => !t.is_empty() && gm(&p[1..], &t[1..]), c => !t.is_empty() && t[0] == c && gm(&p[1..], &t[1..]) } }
    let (d, b) = match pat.rfind('/') { Some(i) => (&pat[..=i], &pat[i + 1..]), None => ("", pat) };
    let mut h: Vec<String> = std::fs::read_dir(if d.is_empty() { "." } else { d }).map(|r| r.flatten().filter_map(|e| { let n = e.file_name().to_string_lossy().into_owned(); ((!n.starts_with('.') || b.starts_with('.')) && gm(b.as_bytes(), n.as_bytes())).then(|| format!("{}{}", d, n)) }).collect()).unwrap_or_default();
    if h.is_empty() { return vec![pat.to_string()]; } h.sort(); h.dedup(); h
}

fn __sh_mktemp() -> String {
    let t = format!("{}/tmp.XXXXXX", std::env::temp_dir().display());
    let b = t.trim_end_matches('X'); let n = t.len() - b.len();
    for i in 0..100000u64 { let s = format!("{}{:0w$x}", b, (std::process::id() as u64 + i * 0x9E37) & ((1u64 << (4 * n.min(16))) - 1), w = n);
        if (std::fs::create_dir(&s)).is_ok() { return s; } }
    String::new()
}

fn __sh_sink(b: &[u8]) {
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    let mut __sh_pbuf0: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("line1\nline2\nTARGET\nline4\nline5\n".as_bytes());
    __sh_pbuf0 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    let _ = __sh_spawn_argv(&["grep", "-A", "2", "TARGET"],Some(&__sh_pbuf0)); 
    let mut __sh_pbuf2: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("line1\nline2\nTARGET\nline4\nline5\n".as_bytes());
    __sh_pbuf2 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    let _ = __sh_spawn_argv(&["grep", "-B", "2", "TARGET"],Some(&__sh_pbuf2)); 
    let mut __sh_pbuf4: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("line1\nline2\nTARGET\nline4\nline5\n".as_bytes());
    __sh_pbuf4 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    let _ = __sh_spawn_argv(&["grep", "-C", "1", "TARGET"],Some(&__sh_pbuf4)); 
    shv!(__SHV_d, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    { let __sh_buf = { let __sh_res = std::env::set_current_dir(shv!(__SHV_d, |v| v.borrow().clone())); __sh_res.is_ok() }; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if !__sh_buf {
        {}
        std::process::exit(1);
    }
    }
    let _ = std::fs::write("temp_file1.txt", "pattern in file1\n");
    let _ = std::fs::write("temp_file2.txt", "no pattern in file2\n");
    let _ = std::fs::write("temp_file3.txt", "pattern in file3\n");
    print!("Recursive search results:\n");
    let _ = __sh_spawn_argv(&[vec!["grep".to_string()], vec!["-r".to_string()], vec!["pattern".to_string()], vec![".".to_string()], __sh_glob("--include=*.txt")].concat().iter().map(String::as_str).collect::<Vec<_>>(),None); 
    print!("Result 2...\n");
    let __sh_pbuf6: Vec<u8> = Vec::new();
    let _ = __sh_spawn(&format!("{}|{}", __sh_wq(&[vec!["grep".to_string()], vec!["-l".to_string()], vec!["pattern".to_string()], __sh_glob("*.txt")].concat().iter().map(String::as_str).collect::<Vec<_>>()), "'sort'"),Some(&__sh_pbuf6)); 
    print!("Result 3...\n");
    let _ = __sh_spawn_argv(&[vec!["grep".to_string()], vec!["-L".to_string()], vec!["pattern".to_string()], __sh_glob("*.txt")].concat().iter().map(String::as_str).collect::<Vec<_>>(),None); 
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
    }
    let matched = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __SH_RC.set(__sh_spawn_argv(&["grep","-c",".*"],Some(format!("{}\n", "test").as_bytes())));
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("  grep_exit: {}", __SH_RC.get());
    println!("  match_count: {}", matched);
    std::process::ExitCode::SUCCESS
}
