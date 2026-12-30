#![allow(non_upper_case_globals)]
use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};
use std::cell::{Cell, RefCell};


static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);
static __SH_STDIN: Mutex<Option<Box<dyn std::io::Read + Send>>> = Mutex::new(None);
static __SH_STDIN_PATH: Mutex<Option<std::path::PathBuf>> = Mutex::new(None);

static __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);

thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
static __SHV_name: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_num: RefCell<String> = const { RefCell::new(String::new()) };
}

fn __sh_read_fields(line: &str, ifs: &str, n: usize) -> Vec<String> { let ch: Vec<char> = line.chars().collect(); let sep = |c: char| ifs.contains(c); let ws = ifs.chars().all(|c| c == ' ' || c == '\t' || c == '\n'); if n <= 1 || ifs.is_empty() { return vec![line.to_string()]; } let mut fields: Vec<String> = Vec::new(); let mut i = 0; while i < ch.len() && sep(ch[i]) { i += 1; } while fields.len() < n - 1 && i < ch.len() { let start = i; while i < ch.len() && !sep(ch[i]) { i += 1; } fields.push(ch[start..i].iter().collect()); if i >= ch.len() { break; } i += 1; if ws { while i < ch.len() && sep(ch[i]) { i += 1; } } } fields.push(ch[i.min(ch.len())..].iter().collect()); fields }

fn __sh_sink(b: &[u8]) {
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn __sh_native_sort(neg: bool, input: Option<&[u8]>, file: &str) -> (Vec<u8>, i32) {
    let data: Vec<u8> = match input { Some(b) => b.to_vec(), None => match std::fs::read(file) { Ok(b) => b, Err(e) => { let es = e.to_string(); eprint!("sort: cannot read: {}: {}\n", file, es.split(" (os error").next().unwrap_or(&es)); return (Vec::new(), 2); } } };
    let mut lines: Vec<&[u8]> = data.split(|&b| b == b'\n').collect();
    if let Some(l) = lines.last() { if l.is_empty() { lines.pop(); } }
    if neg {
        let key = |l: &[u8]| -> f64 { let mut i = 0; while i < l.len() && (l[i] == b' ' || l[i] == b'\t') { i += 1; } let st = i; if i < l.len() && l[i] == b'-' { i += 1; } while i < l.len() && l[i].is_ascii_digit() { i += 1; } if i < l.len() && l[i] == b'.' { i += 1; while i < l.len() && l[i].is_ascii_digit() { i += 1; } } std::str::from_utf8(&l[st..i]).ok().and_then(|t| t.parse::<f64>().ok()).unwrap_or(0.0) };
        lines.sort_by(|x, y| key(x).partial_cmp(&key(y)).unwrap_or(std::cmp::Ordering::Equal).then_with(|| x.cmp(y)));
    } else { lines.sort(); }
    let mut out = Vec::new(); for l in lines { out.extend_from_slice(l); out.push(b'\n'); } (out, 0)
}

fn main() -> std::process::ExitCode {
    let _ = std::fs::write("/tmp/088_data.txt", "b:2\n");
    { let mut __sh_field = std::fs::OpenOptions::new().append(true).create(true).open("/tmp/088_data.txt").unwrap_or_else(|_| { let f = std::fs::File::open("/dev/null").unwrap(); f }); use std::io::Write; let _ = __sh_field.write_all("a:1\n".as_bytes()); }
    { let mut __sh_field = std::fs::OpenOptions::new().append(true).create(true).open("/tmp/088_data.txt").unwrap_or_else(|_| { let f = std::fs::File::open("/dev/null").unwrap(); f }); use std::io::Write; let _ = __sh_field.write_all("c:3\n".as_bytes()); }
    let mut __sh_pbuf0: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    {
        let __oldin = __SH_STDIN.lock().unwrap().take();
        let __oldinp = __SH_STDIN_PATH.lock().unwrap().take();
        *__SH_STDIN.lock().unwrap() = Some(Box::new(std::fs::File::open("/tmp/088_data.txt").unwrap_or_else(|_| { let f = std::fs::File::open("/dev/null").unwrap(); f })));
        *__SH_STDIN_PATH.lock().unwrap() = Some(std::path::PathBuf::from("/tmp/088_data.txt"));
        let _ = {
let mut __sh_while_ran2 = false;
let mut __sh_while_last3 = 0;
while {
let (__sh_line, __sh_gotline) = {let mut br = std::io::BufReader::new(match __SH_STDIN.lock().unwrap().take() { Some(r) => r, None => Box::new(std::io::stdin()) });
let mut b: Vec<u8> = Vec::new();
use std::io::BufRead;
let n = br.read_until(b'\n', &mut b).unwrap_or(0);
*__SH_STDIN.lock().unwrap() = Some(Box::new(std::io::Cursor::new(br.buffer().to_vec())));
if b.last() == Some(&b'\n') { b.pop();
} (String::from_utf8_lossy(&b).to_string(), n > 0)};
let __sh_field: Vec<String> = __sh_read_fields(&__sh_line, ":", 2usize);
shv!(__SHV_name, |v| *v.borrow_mut() = __sh_field.get(0).cloned().unwrap_or_default());
shv!(__SHV_num, |v| *v.borrow_mut() = __sh_field.get(1).cloned().unwrap_or_default());
__SH_RC.set(if __sh_gotline { 0 } else { 1 });
__sh_gotline
} {
    __sh_while_ran2 = true;
    {if !__SH_ARITH_WORD_FAIL.swap(false, Ordering::Relaxed){__sh_sink((format!("{} {}", shv!(__SHV_num, |v| v.borrow().clone()), shv!(__SHV_name, |v| v.borrow().clone()))).as_bytes());
        __sh_sink(b"\n");
        }};
    __sh_while_last3 = (0);
}
if !__sh_while_ran2 { __SH_RC.set(0); } else { __SH_RC.set(__sh_while_last3); }
};
        *__SH_STDIN.lock().unwrap() = __oldin;
        *__SH_STDIN_PATH.lock().unwrap() = __oldinp;
    }
    __sh_pbuf0 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    let _ = { let __sh_nb = __sh_native_sort(true, Some(&__sh_pbuf0), ""); __sh_sink(&__sh_nb.0); __sh_nb.1 }; 
    {
        let mut __sh_status: i32 = 0;
        let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
            std::io::ErrorKind::NotFound => "No such file or directory".into(),
            std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
            std::io::ErrorKind::AlreadyExists => "File exists".into(),
            std::io::ErrorKind::IsADirectory => "Is a directory".into(),
            std::io::ErrorKind::NotADirectory => "Not a directory".into(),
            _ => __e.to_string() } };
        for __sh_path in &vec!["/tmp/088_data.txt".to_string()] {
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
