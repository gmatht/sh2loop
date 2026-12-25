#![allow(non_upper_case_globals)]
use std::sync::Mutex;
use std::cell::{Cell, RefCell};


static __SH_STDIN: Mutex<Option<Box<dyn std::io::Read + Send>>> = Mutex::new(None);
static __SH_STDIN_PATH: Mutex<Option<std::path::PathBuf>> = Mutex::new(None);

thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
static __SHV_gid: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_home: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_info: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_pass: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_shell: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_uid: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_user: RefCell<String> = const { RefCell::new(String::new()) };
}

fn __sh_read_fields(line: &str, ifs: &str, n: usize) -> Vec<String> { let ch: Vec<char> = line.chars().collect(); let sep = |c: char| ifs.contains(c); let ws = ifs.chars().all(|c| c == ' ' || c == '\t' || c == '\n'); if n <= 1 || ifs.is_empty() { return vec![line.to_string()]; } let mut fields: Vec<String> = Vec::new(); let mut i = 0; while i < ch.len() && sep(ch[i]) { i += 1; } while fields.len() < n - 1 && i < ch.len() { let start = i; while i < ch.len() && !sep(ch[i]) { i += 1; } fields.push(ch[start..i].iter().collect()); if i >= ch.len() { break; } i += 1; if ws { while i < ch.len() && sep(ch[i]) { i += 1; } } } fields.push(ch[i.min(ch.len())..].iter().collect()); fields }

fn __sh_regex(text: &str, pat: &str, flags: &str) -> Option<bool> {
    let pat = if flags.contains('i') { format!("(?i){pat}") } else { pat.to_string() };
    match regex::Regex::new(&pat) {
        Ok(re) => Some(re.is_match(text)),
        Err(_) => None,
    }
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    {
        let __oldin = __SH_STDIN.lock().unwrap().take();
        let __oldinp = __SH_STDIN_PATH.lock().unwrap().take();
        *__SH_STDIN.lock().unwrap() = Some(Box::new(std::fs::File::open("/etc/passwd").unwrap_or_else(|_| { let f = std::fs::File::open("/dev/null").unwrap(); f })));
        *__SH_STDIN_PATH.lock().unwrap() = Some(std::path::PathBuf::from("/etc/passwd"));
        let mut __sh_while_ran0 = false;
        let mut __sh_while_last1 = 0;
        while {
let (__sh_line, __sh_gotline) = {let mut br = std::io::BufReader::new(match __SH_STDIN.lock().unwrap().take() { Some(r) => r, None => Box::new(std::io::stdin()) });
let mut b: Vec<u8> = Vec::new();
use std::io::BufRead;
let n = br.read_until(b'\n', &mut b).unwrap_or(0);
*__SH_STDIN.lock().unwrap() = Some(Box::new(std::io::Cursor::new(br.buffer().to_vec())));
if b.last() == Some(&b'\n') { b.pop();
} (String::from_utf8_lossy(&b).to_string(), n > 0)};
let __sh_field: Vec<String> = __sh_read_fields(&__sh_line, ":", 7usize);
shv!(__SHV_user, |v| *v.borrow_mut() = __sh_field.get(0).cloned().unwrap_or_default());
shv!(__SHV_pass, |v| *v.borrow_mut() = __sh_field.get(1).cloned().unwrap_or_default());
shv!(__SHV_uid, |v| *v.borrow_mut() = __sh_field.get(2).cloned().unwrap_or_default());
shv!(__SHV_gid, |v| *v.borrow_mut() = __sh_field.get(3).cloned().unwrap_or_default());
shv!(__SHV_info, |v| *v.borrow_mut() = __sh_field.get(4).cloned().unwrap_or_default());
shv!(__SHV_home, |v| *v.borrow_mut() = __sh_field.get(5).cloned().unwrap_or_default());
shv!(__SHV_shell, |v| *v.borrow_mut() = __sh_field.get(6).cloned().unwrap_or_default());
__SH_RC.set(if __sh_gotline { 0 } else { 1 });
__sh_gotline
} {
            __sh_while_ran0 = true;
            if (shv!(__SHV_uid, |v| v.borrow().trim().parse::<i64>().unwrap_or(0)) > 1000) && (shv!(__SHV_shell, |v| v.borrow().clone()) != "/bin/false") {
                if { let __sh_mapped = __sh_regex(&shv!(__SHV_home, |v| v.borrow().clone()).to_string(), "^/home/", ""); match __sh_mapped { Some(__sh_mapped) => __sh_mapped, None => { __SH_RC.set(2); false } } } {
                    println!("User: {} (UID: {}) - {}", shv!(__SHV_user, |v| v.borrow().clone()), shv!(__SHV_uid, |v| v.borrow().clone()), shv!(__SHV_home, |v| v.borrow().clone()));
                    __SH_RC.set(0);
                } else {
                    __SH_RC.set(0);
                }
            } else {
                __SH_RC.set(0);
            }
            __sh_while_last1 = __SH_RC.get();
        }
        if !__sh_while_ran0 { __SH_RC.set(0); } else { __SH_RC.set(__sh_while_last1); }
        *__SH_STDIN.lock().unwrap() = __oldin;
        *__SH_STDIN_PATH.lock().unwrap() = __oldinp;
    }
    std::process::ExitCode::from(__SH_RC.get() as u8)
}
