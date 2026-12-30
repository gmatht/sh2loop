#![allow(non_upper_case_globals)]
use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};
use std::cell::{Cell, RefCell};


static __SH_STDIN: Mutex<Option<Box<dyn std::io::Read + Send>>> = Mutex::new(None);
static __SH_STDIN_PATH: Mutex<Option<std::path::PathBuf>> = Mutex::new(None);

static __SH_ARITH_ERR: AtomicBool = AtomicBool::new(false);
static __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);

thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
static __SH_OUTFILE_TL: RefCell<Option<std::fs::File>> = const { RefCell::new(None) };
static __SHV___ps_tmp0: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_counter: Cell<i64> = const { Cell::new(0) };
static __SHV_input_file: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_line: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_max_lines: Cell<i64> = const { Cell::new(0) };
}

fn __sh_match_esc(pat: &str, s: &str) -> bool {
    let pat = pat.split('\0').next().unwrap_or(pat);
    let p: Vec<char> = pat.chars().collect();
    fn one(p: &[char], pi: usize, c: char) -> Option<usize> {
        match *p.get(pi)? {
            '*' => None,
            '?' => Some(pi + 1),
            '\\' => if pi + 1 < p.len() && p[pi + 1] == c { Some(pi + 2) } else { None },
            '[' => {
                let mut j = pi + 1;
                let neg = j < p.len() && (p[j] == '!' || p[j] == '^');
                j += neg as usize;
                let (mut hit, mut first) = (false, true);
                while j < p.len() && (p[j] != ']' || first) {
                    let step = if j + 2 < p.len() && p[j + 1] == '-' && p[j + 2] != ']' { 3 } else { 1 };
                    if p[j] <= c && c <= p[j + step - 1] { hit = true; }
                    first = false; j += step;
                }
                if hit != neg { Some(if j < p.len() { j + 1 } else { j }) } else { None }
            }
            ch => if ch == c { Some(pi + 1) } else { None },
        }
    }
    let t: Vec<char> = s.chars().collect();
    let (mut pi, mut ti, mut star, mut mark) = (0usize, 0usize, usize::MAX, 0usize);
    while ti < t.len() {
        if let Some(next) = one(&p, pi, t[ti]) { pi = next; ti += 1; }
        else if p.get(pi) == Some(&'*') { star = pi; mark = ti; pi += 1; }
        else if star != usize::MAX { pi = star + 1; mark += 1; ti = mark; }
        else { return false; }
    }
    while p.get(pi) == Some(&'*') { pi += 1; }
    pi == p.len()
}

fn __sh_regex(text: &str, pat: &str, flags: &str) -> Option<bool> {
    let pat = if flags.contains('i') { format!("(?i){pat}") } else { pat.to_string() };
    match regex::Regex::new(&pat) {
        Ok(re) => Some(re.is_match(text)),
        Err(_) => None,
    }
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
fn main() -> std::process::ExitCode {
    shv!(__SHV_input_file, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    shv!(__SHV_max_lines, |v| v.set(3));
    shv!(__SHV_counter, |v| v.set(0));
    {
        let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create(&shv!(__SHV_input_file, |v| v.borrow().clone())).unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
        {if !__SH_ARITH_WORD_FAIL.swap(false, Ordering::Relaxed){__sh_sink(("# comment\nhas $(sub) here\nplain line\n${param} line\n").as_bytes());}};
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
    }
    shv!(__SHV___ps_tmp0, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    {
        let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create(&shv!(__SHV___ps_tmp0, |v| v.borrow().clone())).unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
        let __sh_pbuf0: Vec<u8> = Vec::new();
        __SH_RC.set('__b:{let mut a=std::process::Command::new("grep");
        a.args(["-v","^#",&*(shv!(__SHV_input_file, |v| v.borrow().clone()))]);
        a.stdout(std::process::Stdio::piped()).stdin(std::process::Stdio::piped());
        let Ok(mut a)=a.spawn()else{break '__b 127
        };
        let mut b=std::process::Command::new("head");
        b.args(["-n","3"]);
        b.stdin(a.stdout.take().unwrap());
        b.stdout(std::process::Stdio::piped());
        let Ok(mut b)=b.spawn()else{let _=a.wait();
        break '__b 127
        };
        let _=std::io::Write::write_all(&mut a.stdin.take().unwrap(),&__sh_pbuf0);
        let o=b.wait_with_output().ok();
        let _=a.wait();
        if let Some(o)=&o{if !o.stdout.is_empty(){__sh_sink(&o.stdout);
        }}o.map_or(1,|o|o.status.code().unwrap_or(1))
        });
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
    }
    {
        let __oldin = __SH_STDIN.lock().unwrap().take();
        let __oldinp = __SH_STDIN_PATH.lock().unwrap().take();
        *__SH_STDIN.lock().unwrap() = Some(Box::new(std::fs::File::open(&shv!(__SHV___ps_tmp0, |v| v.borrow().clone())).unwrap_or_else(|_| { let f = std::fs::File::open("/dev/null").unwrap(); f })));
        *__SH_STDIN_PATH.lock().unwrap() = Some(std::path::PathBuf::from(&shv!(__SHV___ps_tmp0, |v| v.borrow().clone())));
        while {
__SH_RC.set(0);
{ let __sh_buf = {
let (__sh_line, __sh_gotline) = {let mut br = std::io::BufReader::new(match __SH_STDIN.lock().unwrap().take() { Some(r) => r, None => Box::new(std::io::stdin()) });
let mut b: Vec<u8> = Vec::new();
use std::io::BufRead;
let n = br.read_until(b'\n', &mut b).unwrap_or(0);
*__SH_STDIN.lock().unwrap() = Some(Box::new(std::io::Cursor::new(br.buffer().to_vec())));
if b.last() == Some(&b'\n') { b.pop();
} (String::from_utf8_lossy(&b).to_string(), n > 0)};
let __sh_field: Vec<String> = vec![__sh_line.clone()];
shv!(__SHV_line, |v| *v.borrow_mut() = __sh_field.get(0).cloned().unwrap_or_default());
__SH_RC.set(if __sh_gotline { 0 } else { 1 });
__sh_gotline
} && !shv!(__SHV_line, |v| v.borrow().clone()).is_empty(); __SH_RC.set(if __sh_buf { 0 } else { 1 }); if __sh_buf {
    { let __sh_value = (shv!(__SHV_counter, |v| v.get()) < shv!(__SHV_max_lines, |v| v.get())) as i64; __SH_RC.set(if __sh_value != 0 { 0 } else { 1 }); __sh_value };
}
}
__SH_RC.get() == 0
} {
            if { let __sh_mapped = __sh_regex(&shv!(__SHV_line, |v| v.borrow().clone()).to_string(), "^[[:space:]]*#", ""); match __sh_mapped { Some(__sh_mapped) => __sh_mapped, None => { __SH_RC.set(2); false } } } {
                continue;
            }
            if __sh_match_esc("*\\$\\(*\\)*", &shv!(__SHV_line, |v| v.borrow().clone())) {
                println!("Contains command substitution: {}", shv!(__SHV_line, |v| v.borrow().clone()));
            } else if __sh_match_esc("*\\$\\{[^}]*\\}*", &shv!(__SHV_line, |v| v.borrow().clone())) {
                println!("Contains parameter expansion: {}", shv!(__SHV_line, |v| v.borrow().clone()));
            } else if __sh_match_esc("*\\$\\(\\(*\\)\\)*", &shv!(__SHV_line, |v| v.borrow().clone())) {
                println!("Contains arithmetic expansion: {}", shv!(__SHV_line, |v| v.borrow().clone()));
            }
            let __sh_arith_value3 = { let __sh_out = shv!(__SHV_counter, |v| v.get()); shv!(__SHV_counter, |v| v.set(shv!(__SHV_counter, |v| v.get()) +1)); __sh_out };
            let __sh_num4 = if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { 0 } else { __sh_arith_value3 };
            __SH_RC.set(if __sh_num4 != 0 { 0 } else { 1 });
        }
        *__SH_STDIN.lock().unwrap() = __oldin;
        *__SH_STDIN_PATH.lock().unwrap() = __oldinp;
    }
    let __ps_saved_rc = __SH_RC.get();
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
    {
        let mut __sh_status: i32 = 0;
        let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
            std::io::ErrorKind::NotFound => "No such file or directory".into(),
            std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
            std::io::ErrorKind::AlreadyExists => "File exists".into(),
            std::io::ErrorKind::IsADirectory => "Is a directory".into(),
            std::io::ErrorKind::NotADirectory => "Not a directory".into(),
            _ => __e.to_string() } };
        for __sh_path in &vec![shv!(__SHV_input_file, |v| v.borrow().clone())] {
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
