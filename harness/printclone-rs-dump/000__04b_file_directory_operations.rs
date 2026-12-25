#![allow(non_upper_case_globals)]
use std::cell::RefCell;

thread_local! {
static __SHV_d: RefCell<String> = const { RefCell::new(String::new()) };
}

fn __sh_capture_rc_argv(argv: &[&str]) -> String {
    if argv.is_empty() { String::new()} else {
    let mut c = std::process::Command::new(argv[0]);
    c.args(&argv[1..]);
    c.stdout(std::process::Stdio::piped());
    c.spawn().map_or(String::new(), |mut ch| ch.wait_with_output().map_or(String::new(), |o| String::from_utf8_lossy(&o.stdout).trim_end_matches('\n').to_string())) }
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
    print!("=== File and Directory Operations ===\n");
    shv!(__SHV_d, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    { let __sh_buf = { let __sh_res = std::env::set_current_dir(shv!(__SHV_d, |v| v.borrow().clone())); __sh_res.is_ok() };  if !__sh_buf {
        {}
        std::process::exit(1);
    }
    }
    let _ = std::fs::write("a.sh", "a\n");
    let _ = std::fs::write("b.txt", "b\n");
    {
        let mut __sh_status: i32 = 0;
        for __sh_path in &vec!["sub".to_string()] {
            let __sh_res = if false { std::fs::create_dir_all(__sh_path) } else { std::fs::create_dir(__sh_path) };
            match __sh_res {
                Ok(_) => {
                    if false { println!("mkdir: created directory '{}'", __sh_path); }
                }
                Err(__sh_err) => {
                    // MEASURED shapes, which are NOT one format: this host's
                    // mkdir names the path on `File exists` and omits it on
                    // `Permission denied` / `No such file or directory`.
                    match __sh_err.kind() {
                        std::io::ErrorKind::AlreadyExists => eprintln!("mkdir: {}: File exists", __sh_path),
                        std::io::ErrorKind::PermissionDenied => eprintln!("mkdir: Permission denied"),
                        std::io::ErrorKind::NotFound => eprintln!("mkdir: No such file or directory"),
                        _ => eprintln!("mkdir: {}: {}", __sh_path, __sh_err),
                    }
                    __sh_status = 1;
                }
            }
        }
    }
    let _ = std::fs::write("sub/c.sh", "c\n");
    let _ = std::fs::write(".hidden", "x\n");
    let file_list = __sh_capture_rc_argv(&["ls", "-A"]);
    print!("File listing:\n");
    println!("{}", file_list);
    let found_files = __sh_capture_rc_argv(&["find", ".", "-name", "*.sh", "-type", "f"]);
    print!("Found shell scripts:\n");
    println!("{}", found_files);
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
    print!("=== File and Directory Operations Complete ===\n");
    std::process::ExitCode::SUCCESS
}
