#![allow(non_upper_case_globals)]
use std::sync::Mutex;
use std::cell::{Cell, RefCell};


static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
static __SH_OUTFILE_TL: RefCell<Option<std::fs::File>> = const { RefCell::new(None) };
static __SHV___ps_tmp0: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV___ps_tmp1: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV___ps_tmp2: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV___ps_tmp3: RefCell<String> = const { RefCell::new(String::new()) };
}

fn __sh_exec_child(mut c: std::process::Command, input: Option<&[u8]>) -> (Vec<u8>, i32) {
    use std::io::Write;
    use std::process::Stdio;
    if __SH_OUT.lock().unwrap().is_some() || __SH_OUTFILE_TL.with(|v| v.borrow().is_some()) { c.stdout(Stdio::piped()); } else { let _ = std::io::stdout().flush(); }
    if input.is_some() { c.stdin(Stdio::piped()); }
    let Ok(mut ch) = c.spawn() else { return (Vec::new(), 1) };
    if let (Some(d), Some(mut si)) = (input, ch.stdin.take()) { let _ = si.write_all(d); }
    ch.wait_with_output().map_or((Vec::new(), 1), |o| (o.stdout, o.status.code().unwrap_or(1)))
}

fn __sh_spawn_argv(argv: &[&str], input: Option<&[u8]>) -> i32 {
    if argv.is_empty() { return 0; }
    let mut c = std::process::Command::new(argv[0]);
    c.args(&argv[1..]);
    let (out, rc) = __sh_exec_child(c, input);
    __sh_sink(&out);
    rc
}

fn __sh_mktemp() -> String {
    let t = format!("{}/tmp.XXXXXX", std::env::temp_dir().display());
    let b = t.trim_end_matches('X'); let n = t.len() - b.len();
    for i in 0..100000u64 { let s = format!("{}{:0w$x}", b, (std::process::id() as u64 + i * 0x9E37) & ((1u64 << (4 * n.min(16))) - 1), w = n);
        if (std::fs::File::create_new(&s).map(|_| ())).is_ok() { return s; } }
    String::new()
}

fn __sh_sink(b: &[u8]) {
    if __SH_OUTFILE_TL.with(|v| v.borrow_mut().as_mut().is_some_and(|f| { let _ = std::io::Write::write_all(f, b); true })) { return; }
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    print!("== More process substitution examples ==\n");
    { let __sh_buf = {
{
    shv!(__SHV___ps_tmp0, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    {
        let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create(&shv!(__SHV___ps_tmp0, |v| v.borrow().clone())).unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
        let mut __sh_pbuf0: Vec<u8> = Vec::new();
        {
    let __sh_oldout1 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("a\nc\nb\n".as_bytes());
    __sh_pbuf0 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout1);
}
        let _ = __sh_spawn_argv(&["sort"],Some(&__sh_pbuf0)); 
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
    }
    shv!(__SHV___ps_tmp1, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    {
        let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create(&shv!(__SHV___ps_tmp1, |v| v.borrow().clone())).unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
        let mut __sh_pbuf2: Vec<u8> = Vec::new();
        {
    let __sh_oldout3 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("a\nb\nd\n".as_bytes());
    __sh_pbuf2 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout3);
}
        let _ = __sh_spawn_argv(&["sort"],Some(&__sh_pbuf2)); 
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
    }
    if (__sh_spawn_argv(&["diff", &*(shv!(__SHV___ps_tmp0, |v| v.borrow().clone())), &*(shv!(__SHV___ps_tmp1, |v| v.borrow().clone()))],None)) == 0 {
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
            __SH_RC.set(__sh_status);
        }
    }
}
__SH_RC.get() == 0
}; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if !__sh_buf {
        print!("Files differ\n");
    }
    }
    shv!(__SHV___ps_tmp2, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    let _ = std::fs::write(shv!(__SHV___ps_tmp2, |v| v.borrow().clone()), "name1\nname2\n");
    shv!(__SHV___ps_tmp3, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    let _ = std::fs::write(shv!(__SHV___ps_tmp3, |v| v.borrow().clone()), "value1\nvalue2\n");
    let __ps_saved_rc = (__sh_spawn_argv(&["paste", &*(shv!(__SHV___ps_tmp2, |v| v.borrow().clone())), &*(shv!(__SHV___ps_tmp3, |v| v.borrow().clone()))],None));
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
    println!("status: {}", "ok");
    std::process::ExitCode::SUCCESS
}
