#![allow(non_upper_case_globals)]
use std::cell::{Cell, RefCell};


thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
static __SHV___ps_tmp0: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV___ps_tmp1: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV___ps_tmp2: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV___ps_tmp3: RefCell<String> = const { RefCell::new(String::new()) };
}

fn __sh_spawn_argv(argv: &[&str]) -> i32 {
    if argv.is_empty() { return 0; }
    let mut c = std::process::Command::new(argv[0]);
    c.args(&argv[1..]);
    let _ = std::io::Write::flush(&mut std::io::stdout()); (c).spawn().map_or(1, |mut ch| ch.wait().map_or(1, |s| s.code().unwrap_or(1)))
}

fn __sh_mktemp() -> String {
    let t = format!("{}/tmp.XXXXXX", std::env::temp_dir().display());
    let b = t.trim_end_matches('X'); let n = t.len() - b.len();
    for i in 0..100000u64 { let s = format!("{}{:0w$x}", b, (std::process::id() as u64 + i * 0x9E37) & ((1u64 << (4 * n.min(16))) - 1), w = n);
        if (std::fs::File::create_new(&s).map(|_| ())).is_ok() { return s; } }
    String::new()
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    let _ = std::fs::write("/tmp/cmp_a.txt", "abcdefghij\n");
    let _ = std::fs::write("/tmp/cmp_same.txt", "abcdefghij\n");
    let _ = std::fs::write("/tmp/cmp_diff.txt", "abcdeZghij\n");
    let _ = std::fs::write("/tmp/cmp_diff2.txt", "xyzdefghij\n");
    let _ = std::fs::write("/tmp/cmp_short.txt", "abc\n");
    {
        let mut __sh_status: i32 = 0;
        let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
            std::io::ErrorKind::NotFound => "No such file or directory".into(),
            std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
            std::io::ErrorKind::AlreadyExists => "File exists".into(),
            std::io::ErrorKind::IsADirectory => "Is a directory".into(),
            std::io::ErrorKind::NotADirectory => "Not a directory".into(),
            _ => __e.to_string() } };
        for __sh_path in &vec!["/tmp/cmp_empty.txt".to_string()] {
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
    println!("exit: {}", (__sh_spawn_argv(&["cmp", "/tmp/cmp_a.txt", "/tmp/cmp_same.txt"])));
    println!("exit: {}", (__sh_spawn_argv(&["cmp", "/tmp/cmp_a.txt", "/tmp/cmp_diff.txt"])));
    println!("exit: {}", (__sh_spawn_argv(&["cmp", "/tmp/cmp_a.txt", "/tmp/cmp_empty.txt"])));
    println!("exit: {}", (__sh_spawn_argv(&["cmp", "/tmp/cmp_empty.txt", "/tmp/cmp_empty.txt"])));
    println!("-s exit: {}", (__sh_spawn_argv(&["cmp", "-s", "/tmp/cmp_a.txt", "/tmp/cmp_diff.txt"])));
    println!("-s same exit: {}", (__sh_spawn_argv(&["cmp", "-s", "/tmp/cmp_a.txt", "/tmp/cmp_same.txt"])));
    println!("-l exit: {}", (__sh_spawn_argv(&["cmp", "-l", "/tmp/cmp_a.txt", "/tmp/cmp_diff.txt"])));
    println!("-b exit: {}", (__sh_spawn_argv(&["cmp", "-b", "/tmp/cmp_a.txt", "/tmp/cmp_diff.txt"])));
    println!("-n 5 exit: {}", (__sh_spawn_argv(&["cmp", "-n", "5", "/tmp/cmp_a.txt", "/tmp/cmp_diff.txt"])));
    println!("-n 10 exit: {}", (__sh_spawn_argv(&["cmp", "-n", "10", "/tmp/cmp_a.txt", "/tmp/cmp_diff.txt"])));
    println!("-n 10 short exit: {}", (__sh_spawn_argv(&["cmp", "-n", "10", "/tmp/cmp_a.txt", "/tmp/cmp_short.txt"])));
    println!("-i 6 exit: {}", (__sh_spawn_argv(&["cmp", "-i", "6", "/tmp/cmp_a.txt", "/tmp/cmp_diff.txt"])));
    println!("-i 3 exit: {}", (__sh_spawn_argv(&["cmp", "-i", "3", "/tmp/cmp_a.txt", "/tmp/cmp_diff.txt"])));
    println!("-i 0:6 exit: {}", (__sh_spawn_argv(&["cmp", "-i", "0:6", "/tmp/cmp_a.txt", "/tmp/cmp_diff.txt"])));
    println!("-i 5:0 exit: {}", (__sh_spawn_argv(&["cmp", "-i", "5:0", "/tmp/cmp_a.txt", "/tmp/cmp_diff2.txt"])));
    shv!(__SHV___ps_tmp0, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    let _ = std::fs::write(shv!(__SHV___ps_tmp0, |v| v.borrow().clone()), "a\n");
    shv!(__SHV___ps_tmp1, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    let _ = std::fs::write(shv!(__SHV___ps_tmp1, |v| v.borrow().clone()), "a\n");
    let __ps_saved_rc = (__sh_spawn_argv(&["cmp", "-s", &*(shv!(__SHV___ps_tmp0, |v| v.borrow().clone())), &*(shv!(__SHV___ps_tmp1, |v| v.borrow().clone()))]));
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
    println!("aa -s exit: {}", (__ps_saved_rc));
    shv!(__SHV___ps_tmp2, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    let _ = std::fs::write(shv!(__SHV___ps_tmp2, |v| v.borrow().clone()), "b\n");
    shv!(__SHV___ps_tmp3, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    let _ = std::fs::write(shv!(__SHV___ps_tmp3, |v| v.borrow().clone()), "c\n");
    let __ps_saved_rc = (__sh_spawn_argv(&["cmp", "-s", &*(shv!(__SHV___ps_tmp2, |v| v.borrow().clone())), &*(shv!(__SHV___ps_tmp3, |v| v.borrow().clone()))]));
    {
        let mut __sh_status: i32 = 0;
        let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
            std::io::ErrorKind::NotFound => "No such file or directory".into(),
            std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
            std::io::ErrorKind::AlreadyExists => "File exists".into(),
            std::io::ErrorKind::IsADirectory => "Is a directory".into(),
            std::io::ErrorKind::NotADirectory => "Not a directory".into(),
            _ => __e.to_string() } };
        for __sh_path in &vec![shv!(__SHV___ps_tmp2, |v| v.borrow().clone()), shv!(__SHV___ps_tmp3, |v| v.borrow().clone())] {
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
    println!("bc -s exit: {}", (__ps_saved_rc));
    {
        let mut __sh_status: i32 = 0;
        let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
            std::io::ErrorKind::NotFound => "No such file or directory".into(),
            std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
            std::io::ErrorKind::AlreadyExists => "File exists".into(),
            std::io::ErrorKind::IsADirectory => "Is a directory".into(),
            std::io::ErrorKind::NotADirectory => "Not a directory".into(),
            _ => __e.to_string() } };
        for __sh_path in &vec!["/tmp/cmp_a.txt".to_string(), "/tmp/cmp_same.txt".to_string(), "/tmp/cmp_diff.txt".to_string(), "/tmp/cmp_diff2.txt".to_string(), "/tmp/cmp_short.txt".to_string(), "/tmp/cmp_empty.txt".to_string()] {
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
        __SH_RC.set(__sh_status);
    }
    std::process::ExitCode::from(__SH_RC.get() as u8)
}
