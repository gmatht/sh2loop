#![allow(non_upper_case_globals)]
use std::sync::Mutex;
use std::cell::{Cell, RefCell};


static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
static __SHV_iface: RefCell<String> = const { RefCell::new(String::new()) };
}

fn __sh_exec_child(mut c: std::process::Command, input: Option<&[u8]>) -> (Vec<u8>, i32) {
    use std::io::Write;
    use std::process::Stdio;
    if __SH_OUT.lock().unwrap().is_some() { c.stdout(Stdio::piped()); } else { let _ = std::io::stdout().flush(); }
    if input.is_some() { c.stdin(Stdio::piped()); }
    let Ok(mut ch) = c.spawn() else { return (Vec::new(), 1) };
    if let (Some(d), Some(mut si)) = (input, ch.stdin.take()) { let _ = si.write_all(d); }
    ch.wait_with_output().map_or((Vec::new(), 1), |o| (o.stdout, o.status.code().unwrap_or(1)))
}

fn __sh_spawn(cmd: &str, input: Option<&[u8]>) -> i32 {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]);
    let (out, rc) = __sh_exec_child(c, input);
    __sh_sink(&out);
    rc
}

fn __sh_split_words(s: &str) -> Vec<String> {
    s.split(|c: char| c == ' ' || c == '\t' || c == '\n').filter(|w| !w.is_empty()).map(str::to_string).collect()
}

fn __sh_sink(b: &[u8]) {
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    let mut ip = String::new();
    let pretty_name = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf0: Vec<u8> = Vec::new();
    let _ = __sh_spawn(&format!("{}|{}", "'awk' '-F' '=' '$1 ~ /PATTERN/ {print $2}' '/dev/null'", "'sed' 's/\"//g'"),Some(&__sh_pbuf0)); 
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    let __sh_items2 = __sh_split_words(&{
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf1: Vec<u8> = Vec::new();
    let _ = __sh_spawn(&format!("{}|{}", "'cmd'", "'awk' '{print $1}'"),Some(&__sh_pbuf1)); 
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
});
    let mut __sh_index3: usize = 0;
    loop {
    if !(__sh_index3 < __sh_items2.len()) { break; }
        shv!(__SHV_iface, |v| *v.borrow_mut() = __sh_items2[__sh_index3].clone());
        if shv!(__SHV_iface, |v| v.borrow().clone()) != "" {
            ip = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf4: Vec<u8> = Vec::new();
    __SH_RC.set(__sh_spawn(&format!("{}|{}", format!("{}|{}", "'cmd'", "'awk' '{print$3}'"), "'sed' 's|\\(.*\\)/.*|\\1|'"),Some(&__sh_pbuf4)));
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
            print!("pretty_name=[{}]\n", pretty_name);
            println!("{}", ip);
            __SH_RC.set(0);
        } else {
            __SH_RC.set(0);
        }
    __sh_index3 += 1;
    }
    std::process::ExitCode::from(__SH_RC.get() as u8)
}
