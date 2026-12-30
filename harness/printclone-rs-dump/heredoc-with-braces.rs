
use std::cell::Cell;
thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
}

thread_local! { #[allow(non_upper_case_globals)] static __SHV_d: std::cell::RefCell<String> = const { std::cell::RefCell::new(String::new()) }; }

fn __sh_atoi(s: &str) -> i64 {
    let t = s.trim();
    if let Some(h) = t.strip_prefix("0x").or_else(|| t.strip_prefix("0X")) {
        return i64::from_str_radix(h, 16).unwrap_or(0);
    }
    t.parse::<i64>().unwrap_or(0)
}

fn __sh_split_words(s: &str) -> Vec<String> {
    s.split(|c: char| c == ' ' || c == '\t' || c == '\n').filter(|w| !w.is_empty()).map(str::to_string).collect()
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
    { let __sh_res = std::env::set_current_dir(shv!(__SHV_d, |v| v.borrow().clone())); let _ = if __sh_res.is_ok() { 0 } else { 1 }; };
    __SH_RC.set('__b:{let mut c=std::process::Command::new(["cat"][0]);
        c.args(&["cat"][1..]);
        match std::fs::File::create("test.py"){Ok(f)=>{c.stdout(std::process::Stdio::from(f));
        },Err(_)=>break '__b 1
        }c.stdin(std::process::Stdio::piped());
        let Ok(mut ch)=c.spawn()else{break '__b 127
        };
        if let Some(d)=Some("def foo():\n    if True:\n        return {\"key\": \"value\"}\n".as_bytes()){let _=std::io::Write::write_all(&mut ch.stdin.take().unwrap(),d);
        }ch.wait().map_or(1,|s|s.code().unwrap_or(1))
        });
    print!("wrote {} bytes to {}\n", __sh_atoi(&__sh_split_words(&'b:{let mut c=std::process::Command::new(["wc", "-c"][0]);
        c.args(&["wc", "-c"][1..]);
        c.stdout(std::process::Stdio::piped());
        match std::fs::File::open("test.py"){Ok(f)=>{c.stdin(std::process::Stdio::from(f));
        },Err(_)=>break 'b String::new()
        }let Ok(mut ch)=c.spawn()else{break 'b String::new()
        };
        ch.wait_with_output().map(|o|String::from_utf8_lossy(&o.stdout).trim_end_matches('\n').to_string()).unwrap_or_default()
        }).join(" ")), "test.py");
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
