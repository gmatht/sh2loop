#![allow(non_upper_case_globals)]
use std::cell::{Cell, RefCell};


thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
static __SHV_d: RefCell<String> = const { RefCell::new(String::new()) };
}

fn __sh_exec_child(mut c: std::process::Command, input: Option<&[u8]>) -> i32 {
    use std::io::Write;
    use std::process::Stdio;
    let _ = std::io::stdout().flush();
    if input.is_some() { c.stdin(Stdio::piped()); }
    let Ok(mut ch) = c.spawn() else { return 1 };
    if let (Some(d), Some(mut si)) = (input, ch.stdin.take()) { let _ = si.write_all(d); }
    ch.wait().map_or(1, |s| s.code().unwrap_or(1))
}

fn __sh_spawn(cmd: &str, input: Option<&[u8]>) -> i32 {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]);
    __sh_exec_child(c, input)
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
    let _ = std::fs::write("file.txt", "apple\napple\n");
    let _ = std::fs::write("note.txt", "hello.txt\n");
    let _ = std::fs::write("s.sh", "function f() { echo hi; }\n");
    let __sh_pbuf0: Vec<u8> = Vec::new();
    let _ = __sh_spawn(&format!("{}|{}", format!("{}|{}", "'ls'", "'grep' '\\.txt$'"), "'wc' '-l'"),Some(&__sh_pbuf0)); 
    println!();
    let __sh_pbuf1: Vec<u8> = Vec::new();
    let _ = __sh_spawn(&format!("{}|{}", format!("{}|{}", format!("{}|{}", "'cat' 'file.txt'", "'sort'"), "'uniq' '-c'"), "'sort' '-n' '-r'"),Some(&__sh_pbuf1)); 
    println!();
    let __sh_pbuf2: Vec<u8> = Vec::new();
    let _ = __sh_spawn(&format!("{}|{}", format!("{}|{}", "'find' '.' '-name' '*.sh'", "'xargs' 'grep' '-l' 'function'"), "'tr' '-d' '\\\\/'"),Some(&__sh_pbuf2)); 
    println!();
    let __sh_pbuf3: Vec<u8> = Vec::new();
    let _ = __sh_spawn(&format!("{}|{}", format!("{}|{}", "'cat' 'file.txt'", "'tr' 'a' 'b'"), "'grep' 'hello'"),Some(&__sh_pbuf3)); 
    println!();
    let __sh_pbuf4: Vec<u8> = Vec::new();
    let _ = __sh_spawn(&format!("{}|{}", format!("{}|{}", "'cat' 'file.txt'", "'sort'"), "'grep' 'hello'"),Some(&__sh_pbuf4)); 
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
