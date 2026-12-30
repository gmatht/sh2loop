#![allow(non_upper_case_globals)]
use std::sync::Mutex;
use std::cell::{Cell, RefCell};


static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
static __SHV_d: RefCell<String> = const { RefCell::new(String::new()) };
}

fn __sh_q(s: &str) -> String { format!("'{}'", s.replace('\'', "'\\''")) }

fn __sh_exec_child(mut c: std::process::Command) -> (Vec<u8>, i32) {
    use std::io::Write;
    use std::process::Stdio;
    if __SH_OUT.lock().unwrap().is_some() { c.stdout(Stdio::piped()); } else { let _ = std::io::stdout().flush(); }
    let Ok(mut ch) = c.spawn() else { return (Vec::new(), 1) };
    ch.wait_with_output().map_or((Vec::new(), 1), |o| (o.stdout, o.status.code().unwrap_or(1)))
}

fn __sh_spawn(cmd: &str) -> i32 {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]);
    let (out, rc) = __sh_exec_child(c);
    __sh_sink(&out);
    rc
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
    print!("=== File Manipulation Commands ===\n");
    print!("=== cp command ===\n");
    shv!(__SHV_d, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    { let __sh_buf = { let __sh_res = std::env::set_current_dir(shv!(__SHV_d, |v| v.borrow().clone())); __sh_res.is_ok() }; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if !__sh_buf {
        {}
        std::process::exit(1);
    }
    }
    println!();
    let _ = std::fs::write("test_file.txt", "test content\n");
    let cp_result = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    { let __sh_buf = {
{
    let __sh_src = "test_file.txt".to_string();
    let __sh_dst = "test_file_copy.txt".to_string();
    let __sh_target = if std::path::Path::new(&__sh_dst).is_dir() {
        let __sh_name = std::path::Path::new(&__sh_src).file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
        std::path::Path::new(&__sh_dst).join(__sh_name)
    } else {
        std::path::PathBuf::from(&__sh_dst)
    };
    if std::path::Path::new(&__sh_src).is_dir() {
    } else if let Err(_) = std::fs::copy(&__sh_src, &__sh_target) {
    } else {
        __SH_RC.set(0);
    }
}
__SH_RC.get() == 0
}; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if __sh_buf {
        __sh_sink("Copy successful\n".as_bytes());
    }
    }
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("Copy result: {}", cp_result);
    { let __sh_buf = {
(__sh_spawn(&format!("{} 2> {}", "'ls' 'test_file.txt' 'test_file_copy.txt' 'test_file_moved.txt'", __sh_q("/dev/null")))) == 0
}; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if !__sh_buf {
        print!("No test files found\n");
    }
    }
    println!();
    print!("=== mv command ===\n");
    let mv_result = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    { let __sh_buf = {
{
    let __sh_src = "test_file_copy.txt".to_string();
    let __sh_dst = "test_file_moved.txt".to_string();
    let __sh_target = if std::path::Path::new(&__sh_dst).is_dir() {
        let __sh_name = std::path::Path::new(&__sh_src).file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
        std::path::Path::new(&__sh_dst).join(__sh_name)
    } else {
        std::path::PathBuf::from(&__sh_dst)
    };
    match std::fs::rename(&__sh_src, &__sh_target) {
        Ok(()) => { }
        Err(e) if e.kind() == std::io::ErrorKind::CrossesDevices => {
            // EXDEV (cross-filesystem): fall back to copy+delete like GNU mv.
            let __sh_st = std::process::Command::new("mv").arg(&__sh_src).arg(&__sh_target).status();
            match __sh_st { Ok(s) if s.success() => __SH_RC.set(0), _ => __SH_RC.set(1) }
        }
        Err(_) => { __SH_RC.set(1); }
    }
}
__SH_RC.get() == 0
}; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if __sh_buf {
        __sh_sink("Move successful\n".as_bytes());
    }
    }
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("Move result: {}", mv_result);
    { let __sh_buf = {
(__sh_spawn(&format!("{} 2> {}", "'ls' 'test_file.txt' 'test_file_copy.txt' 'test_file_moved.txt'", __sh_q("/dev/null")))) == 0
}; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if !__sh_buf {
        print!("No test files found\n");
    }
    }
    println!();
    print!("=== rm command ===\n");
    let rm_result = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    { let __sh_buf = {
{
    let mut __sh_status: i32 = 0;
    let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
        std::io::ErrorKind::NotFound => "No such file or directory".into(),
        std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
        std::io::ErrorKind::AlreadyExists => "File exists".into(),
        std::io::ErrorKind::IsADirectory => "Is a directory".into(),
        std::io::ErrorKind::NotADirectory => "Not a directory".into(),
        _ => __e.to_string() } };
    for __sh_path in &vec!["test_file.txt".to_string(), "test_file_moved.txt".to_string()] {
        match std::fs::symlink_metadata(__sh_path) {
            Ok(__sh_mapped) => {
        if __sh_mapped.is_dir() {
            eprintln!("rm: cannot remove '{}': Is a directory", __sh_path);
            __sh_status = 1;
            continue;
        }
        let __sh_res = std::fs::remove_file(__sh_path);
                if let Err(__sh_err) = __sh_res {
                    eprintln!("rm: cannot remove '{}': {}", __sh_path, err_text(&__sh_err));
                    __sh_status = 1;
                }
            }
            Err(__sh_err) => {
                    eprintln!("rm: cannot remove '{}': {}", __sh_path, err_text(&__sh_err));
                    __sh_status = 1;
            }
        }
    }
    __SH_RC.set(__sh_status);
}
__SH_RC.get() == 0
}; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if __sh_buf {
        __sh_sink("Remove successful\n".as_bytes());
    }
    }
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("Remove result: {}", rm_result);
    { let __sh_buf = {
(__sh_spawn(&format!("{} 2> {}", "'ls' 'test_file.txt' 'test_file_copy.txt' 'test_file_moved.txt'", __sh_q("/dev/null")))) == 0
}; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if !__sh_buf {
        print!("No test files found\n");
    }
    }
    println!();
    print!("=== mkdir command ===\n");
    let mkdir_result = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    { let __sh_buf = {
{
    let mut __sh_status: i32 = 0;
    for __sh_path in &vec!["test_dir".to_string()] {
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
    __SH_RC.set(__sh_status);
}
__SH_RC.get() == 0
}; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if __sh_buf {
        __sh_sink("Directory created\n".as_bytes());
    }
    }
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("Mkdir result: {}", mkdir_result);
    {
        let mut __sh_status: i32 = 0;
        let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
            std::io::ErrorKind::NotFound => "No such file or directory".into(),
            std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
            std::io::ErrorKind::AlreadyExists => "File exists".into(),
            std::io::ErrorKind::IsADirectory => "Is a directory".into(),
            std::io::ErrorKind::NotADirectory => "Not a directory".into(),
            _ => __e.to_string() } };
        for __sh_path in &vec!["test_dir/file".to_string()] {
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
    { let __sh_buf = {
(__sh_spawn(&format!("{} 2> {}", "'ls' 'test_dir'", __sh_q("/dev/null")))) == 0
}; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if !__sh_buf {
        print!("Directory not found\n");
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
        for __sh_path in &vec!["test_dir/file".to_string()] {
            match std::fs::symlink_metadata(__sh_path) {
                Ok(__sh_mapped) => {
            if __sh_mapped.is_dir() {
                eprintln!("rm: cannot remove '{}': Is a directory", __sh_path);
                __sh_status = 1;
                continue;
            }
            let __sh_res = std::fs::remove_file(__sh_path);
                    if let Err(__sh_err) = __sh_res {
                        eprintln!("rm: cannot remove '{}': {}", __sh_path, err_text(&__sh_err));
                        __sh_status = 1;
                    }
                }
                Err(__sh_err) => {
                        eprintln!("rm: cannot remove '{}': {}", __sh_path, err_text(&__sh_err));
                        __sh_status = 1;
                }
            }
        }
    }
    {
        let mut __sh_status: i32 = 0;
        let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
            std::io::ErrorKind::NotFound => "No such file or directory".into(),
            std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
            std::io::ErrorKind::NotADirectory => "Not a directory".into(),
            std::io::ErrorKind::DirectoryNotEmpty => "Directory not empty".to_string(),
            _ => __e.to_string() } };
        for __sh_path in &vec!["test_dir".to_string()] {
            if let Err(__sh_err) = std::fs::remove_dir(__sh_path) {
                eprintln!("rmdir: failed to remove '{}': {}", __sh_path, err_text(&__sh_err));
                __sh_status = 1;
            }
        }
    }
    println!();
    print!("=== touch command ===\n");
    let touch_result = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    { let __sh_buf = {
{
    let mut __sh_status: i32 = 0;
    let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
        std::io::ErrorKind::NotFound => "No such file or directory".into(),
        std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
        std::io::ErrorKind::AlreadyExists => "File exists".into(),
        std::io::ErrorKind::IsADirectory => "Is a directory".into(),
        std::io::ErrorKind::NotADirectory => "Not a directory".into(),
        _ => __e.to_string() } };
    for __sh_path in &vec!["test_file.txt".to_string()] {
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
    __SH_RC.set(__sh_status);
}
__SH_RC.get() == 0
}; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if __sh_buf {
        __sh_sink("File touched\n".as_bytes());
    }
    }
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("Touch result: {}", touch_result);
    println!();
    {
        let mut __sh_status: i32 = 0;
        let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
            std::io::ErrorKind::NotFound => "No such file or directory".into(),
            std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
            std::io::ErrorKind::AlreadyExists => "File exists".into(),
            std::io::ErrorKind::IsADirectory => "Is a directory".into(),
            std::io::ErrorKind::NotADirectory => "Not a directory".into(),
            _ => __e.to_string() } };
        for __sh_path in &vec!["test_file.txt".to_string(), "test_file_copy.txt".to_string(), "test_file_moved.txt".to_string()] {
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
    { let __sh_buf = {
(__sh_spawn(&format!("{} 2> {}", "'rm' '-r' '-f' 'test_dir'", __sh_q("/dev/null")))) == 0
}; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if !__sh_buf {
    }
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
