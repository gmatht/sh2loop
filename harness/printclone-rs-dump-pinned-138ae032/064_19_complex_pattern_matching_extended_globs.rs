#![allow(non_upper_case_globals)]
use std::cell::{Cell, RefCell};


thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
static __SHV_d: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_file: RefCell<String> = const { RefCell::new(String::new()) };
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

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    shv!(__SHV_d, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    { let __sh_buf = { let __sh_res = std::env::set_current_dir(shv!(__SHV_d, |v| v.borrow().clone())); __sh_res.is_ok() }; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if !__sh_buf {
        {}
        std::process::exit(1);
    }
    }
    {
        let mut __sh_status: i32 = 0;
        let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
            std::io::ErrorKind::NotFound => "No such file or directory".into(),
            std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
            std::io::ErrorKind::AlreadyExists => "File exists".into(),
            std::io::ErrorKind::IsADirectory => "Is a directory".into(),
            std::io::ErrorKind::NotADirectory => "Not a directory".into(),
            _ => __e.to_string() } };
        for __sh_path in &vec!["a.txt".to_string(), "b.log".to_string(), "c.dat".to_string(), "x.yz".to_string()] {
            match std::fs::OpenOptions::new().create(true).append(true).open(__sh_path) {
                Ok(__sh_field) => { let _ = __sh_field.set_modified(std::time::SystemTime::now()); }
                // `touch DIR` is a legal time update: append-open refuses a
                // directory, so the directory is opened read-only for the same
                // `set_modified` (bash succeeds here; without this the arm would
                // print a diagnostic bash never prints).
                Err(__sh_err) if __sh_err.kind() == std::io::ErrorKind::IsADirectory => {
                    match std::fs::File::open(__sh_path) {
                        Ok(__sh_field) => { let _ = __sh_field.set_modified(std::time::SystemTime::now()); }
                        Err(__sh_err) => {
                            eprintln!("touch: cannot touch '{}': {}", __sh_path, err_text(&__sh_err));
                            __sh_status = 1;
                        }
                    }
                }
                Err(__sh_err) => {
                    eprintln!("touch: cannot touch '{}': {}", __sh_path, err_text(&__sh_err));
                    __sh_status = 1;
                }
            }
        }
    }
    let __sh_items0 = [__sh_glob("*.txt"), __sh_glob("*.log"), __sh_glob("*.dat")].concat();
    let mut __sh_index1: usize = 0;
    loop {
    if !(__sh_index1 < __sh_items0.len()) { break; }
        shv!(__SHV_file, |v| *v.borrow_mut() = __sh_items0[__sh_index1].clone());
        if (shv!(__SHV_file, |v| v.borrow().clone()).ends_with(".txt")) || (shv!(__SHV_file, |v| v.borrow().clone()).ends_with(".log")) {
            println!("Text file: {}", shv!(__SHV_file, |v| v.borrow().clone()));
        } else if shv!(__SHV_file, |v| v.borrow().clone()).ends_with(".dat") {
            println!("Data file: {}", shv!(__SHV_file, |v| v.borrow().clone()));
        } else {
            println!("Other file: {}", shv!(__SHV_file, |v| v.borrow().clone()));
        }
    __sh_index1 += 1;
    }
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
