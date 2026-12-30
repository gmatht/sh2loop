use std::sync::Mutex;

use std::cell::Cell;
thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
}

static __SH_STDIN: Mutex<Option<Box<dyn std::io::Read + Send>>> = Mutex::new(None);
static __SH_STDIN_PATH: Mutex<Option<std::path::PathBuf>> = Mutex::new(None);

thread_local! { #[allow(non_upper_case_globals)] static __SHV_word: std::cell::RefCell<String> = const { std::cell::RefCell::new(String::new()) }; }

fn __sh_readline() -> (String, bool) { let mut br = std::io::BufReader::new(match __SH_STDIN.lock().unwrap().take() { Some(r) => r, None => Box::new(std::io::stdin()) }); let mut b: Vec<u8> = Vec::new(); use std::io::BufRead; let n = br.read_until(b'\n', &mut b).unwrap_or(0); *__SH_STDIN.lock().unwrap() = Some(Box::new(std::io::Cursor::new(br.buffer().to_vec()))); if b.last() == Some(&b'\n') { b.pop(); } (String::from_utf8_lossy(&b).to_string(), n > 0) }

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    let _ = std::fs::write("/tmp/084_test.txt", "hello\n");
    { let mut __sh_field = std::fs::OpenOptions::new().append(true).create(true).open("/tmp/084_test.txt").unwrap_or_else(|_| { let f = std::fs::File::open("/dev/null").unwrap(); f }); use std::io::Write; let _ = __sh_field.write_all("world\n".as_bytes()); }
    {
        let __oldin = __SH_STDIN.lock().unwrap().take();
        let __oldinp = __SH_STDIN_PATH.lock().unwrap().take();
        *__SH_STDIN.lock().unwrap() = Some(Box::new(std::fs::File::open("/tmp/084_test.txt").unwrap_or_else(|_| { let f = std::fs::File::open("/dev/null").unwrap(); f })));
        *__SH_STDIN_PATH.lock().unwrap() = Some(std::path::PathBuf::from("/tmp/084_test.txt"));
        while {
let (__sh_line, __sh_gotline) = __sh_readline();
let __sh_field: Vec<String> = vec![__sh_line.clone()];
shv!(__SHV_word, |v| *v.borrow_mut() = __sh_field.get(0).cloned().unwrap_or_default());
__SH_RC.set(if __sh_gotline { 0 } else { 1 });
__sh_gotline
} {
            println!("{}", shv!(__SHV_word, |v| v.borrow().clone()).chars().map(|__sh_ch| match "abcdefghijklmnopqrstuvwxyz".chars().position(|__sh_from_ch| __sh_from_ch == __sh_ch) { Some(i) => "ABCDEFGHIJKLMNOPQRSTUVWXYZ".chars().nth(i.min(25)).unwrap_or(__sh_ch), None => __sh_ch }).collect::<String>());
            __SH_RC.set((0) as i32);
        }
        *__SH_STDIN.lock().unwrap() = __oldin;
        *__SH_STDIN_PATH.lock().unwrap() = __oldinp;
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
        for __sh_path in &vec!["/tmp/084_test.txt".to_string()] {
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
