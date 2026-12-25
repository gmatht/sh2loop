#![allow(non_upper_case_globals)]
use std::sync::Mutex;
use std::cell::RefCell;

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

thread_local! {
static __SH_OUTFILE_TL: RefCell<Option<std::fs::File>> = const { RefCell::new(None) };
static __SHV___ps_tmp0: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV___ps_tmp1: RefCell<String> = const { RefCell::new(String::new()) };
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
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn __sh_pipe_argv(stages: &[Vec<&str>], input: &[u8]) -> i32 {
    use std::process::Stdio;
    let sink_on = __SH_OUT.lock().unwrap().is_some() || __SH_OUTFILE_TL.with(|v| v.borrow().is_some());
    if !sink_on { let _ = std::io::Write::flush(&mut std::io::stdout()); }
    let n = stages.len(); let mut prev = None; let mut chs = Vec::new();
    for (i, a) in stages.iter().enumerate() { let last = i + 1 == n;
        let mut c = std::process::Command::new(a[0]); c.args(&a[1..]);
        c.stdin(if i == 0 { Stdio::piped() } else { Stdio::from(prev.take().unwrap()) });
        if !last || sink_on { c.stdout(Stdio::piped()); }
        match c.spawn() { Ok(mut ch) => { if !last { prev = ch.stdout.take(); } chs.push(ch); }, Err(_) => { for mut ch in chs { let _ = ch.kill(); let _ = ch.wait(); } return 1; } } }
    if let Some(mut si) = chs[0].stdin.take() { let _ = std::io::Write::write_all(&mut si, input); }
    let last = chs.len() - 1; let o = chs.remove(last).wait_with_output().ok();
    for ch in &mut chs[..last] { let _ = ch.wait(); }
    if let Some(o) = o { if sink_on && !o.stdout.is_empty() { __sh_sink(&o.stdout); } o.status.code().unwrap_or(1) } else { 1 }
}

fn main() -> std::process::ExitCode {
    shv!(__SHV___ps_tmp0, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    {
        let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create(&shv!(__SHV___ps_tmp0, |v| v.borrow().clone())).unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
        let __sh_pbuf0: Vec<u8> = Vec::new();
        let _ = __sh_pipe_argv(&[vec!["cut", "-d", ":", "-f", "1", "/etc/passwd"], vec!["sort"]], &__sh_pbuf0); 
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
    }
    shv!(__SHV___ps_tmp1, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    {
        let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create(&shv!(__SHV___ps_tmp1, |v| v.borrow().clone())).unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
        let __sh_pbuf1: Vec<u8> = Vec::new();
        let _ = __sh_pipe_argv(&[vec!["cut", "-d", ":", "-f", "3", "/etc/passwd"], vec!["sort", "-n"]], &__sh_pbuf1); 
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
    }
    let __sh_pbuf2: Vec<u8> = Vec::new();
    let __ps_saved_rc = (__sh_pipe_argv(&[vec!["paste", &*(shv!(__SHV___ps_tmp0, |v| v.borrow().clone())), &*(shv!(__SHV___ps_tmp1, |v| v.borrow().clone()))], vec!["head", "-10"]], &__sh_pbuf2));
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
    println!("exit: {}", (__ps_saved_rc));
    std::process::ExitCode::SUCCESS
}
