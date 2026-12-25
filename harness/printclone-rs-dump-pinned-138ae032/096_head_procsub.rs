#![allow(non_upper_case_globals)]
use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};
use std::cell::RefCell;

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

static __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);

thread_local! {
static __SH_OUTFILE_TL: RefCell<Option<std::fs::File>> = const { RefCell::new(None) };
static __SHV___ps_tmp0: RefCell<String> = const { RefCell::new(String::new()) };
}

fn __sh_exec_child(mut c: std::process::Command) -> (Vec<u8>, i32) {
    use std::io::Write;
    use std::process::Stdio;
    if __SH_OUT.lock().unwrap().is_some() || __SH_OUTFILE_TL.with(|v| v.borrow().is_some()) { c.stdout(Stdio::piped()); } else { let _ = std::io::stdout().flush(); }
    let Ok(mut ch) = c.spawn() else { return (Vec::new(), 1) };
    ch.wait_with_output().map_or((Vec::new(), 1), |o| (o.stdout, o.status.code().unwrap_or(1)))
}

fn __sh_sink(b: &[u8]) {
    if __SH_OUTFILE_TL.with(|v| v.borrow_mut().as_mut().is_some_and(|f| { let _ = std::io::Write::write_all(f, b); true })) { return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn __sh_spawn_argv(argv: &[&str]) -> i32 {
    if argv.is_empty() { return 0; }
    let mut c = std::process::Command::new(argv[0]);
    c.args(&argv[1..]);
    let (out, rc) = __sh_exec_child(c);
    __sh_sink(&out);
    rc
}

fn main() -> std::process::ExitCode {
    shv!(__SHV___ps_tmp0, |v| *v.borrow_mut() = { let __sh_ch = {
        let mut __sh_g = String::new();
        for i in 0..100000u64 {
        let s = format!("{}/tmp.{:06x}", std::env::temp_dir().display(), (std::process::id() as u64 + i * 0x9E37) & 0xffffff);
        if (std::fs::File::create_new(&s).map(|_| ())).is_ok() { __sh_g = s;
        break;
        } } __sh_g 
        }; let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    { let __sh_path = shv!(__SHV___ps_tmp0, |v| v.borrow().clone()); let _ = std::fs::remove_file(&__sh_path); let _ = std::process::Command::new("mkfifo").arg(&__sh_path).status(); }
    let __ps_tmp_loc = shv!(__SHV___ps_tmp0, |v| v.borrow().clone());
    std::thread::spawn(move || { 
    let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create(&__ps_tmp_loc).unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
    loop {
        {if !__SH_ARITH_WORD_FAIL.swap(false, Ordering::Relaxed){__sh_sink((".").as_bytes());__sh_sink(b"\n");}};
        std::thread::sleep(std::time::Duration::from_secs_f64(("1").trim().parse::<f64>().unwrap_or(0.0).max(0.0)));
    }
 });
    let __ps_saved_rc = (__sh_spawn_argv(&["head", &*(shv!(__SHV___ps_tmp0, |v| v.borrow().clone()))]));
    {
        let mut __sh_status: i32 = 0;
        let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
            std::io::ErrorKind::NotFound => "No such file or directory".into(),
            std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
            std::io::ErrorKind::AlreadyExists => "File exists".into(),
            std::io::ErrorKind::IsADirectory => "Is a directory".into(),
            std::io::ErrorKind::NotADirectory => "Not a directory".into(),
            _ => __e.to_string() } };
        for __sh_path in &vec![shv!(__SHV___ps_tmp0, |v| v.borrow().clone())] {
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
    println!("exit: {}", (__ps_saved_rc));
    std::process::ExitCode::SUCCESS
}
