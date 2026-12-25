use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

fn __sh_capture_rc_argv(argv: &[&str]) -> String {
    if argv.is_empty() { String::new()} else {
    let mut c = std::process::Command::new(argv[0]);
    c.args(&argv[1..]);
    c.stdout(std::process::Stdio::piped());
    c.spawn().map_or(String::new(), |mut ch| ch.wait_with_output().map_or(String::new(), |o| String::from_utf8_lossy(&o.stdout).trim_end_matches('\n').to_string())) }
}
fn __sh_split_words(s: &str) -> Vec<String> {
    s.split(|c: char| c == ' ' || c == '\t' || c == '\n').filter(|w| !w.is_empty()).map(str::to_string).collect()
}
fn __sh_basename_args(argv: &[String]) -> Option<String> {
    if argv.is_empty() {
        eprintln!("basename: missing operand\nTry 'basename --help' for more information.");
        return None;
    }
    if argv.len() > 2 {
        eprintln!("basename: extra operand '{}'\nTry 'basename --help' for more information.", argv[2]);
        return None;
    }
    let p = &argv[0];
    let body = p.trim_end_matches('/');
    let mut out = if p.is_empty() {
        String::new()
    } else if body.is_empty() {
        "/".to_string()
    } else {
        match body.rfind('/') { Some(i) => body[i + 1..].to_string(), None => body.to_string() }
    };
    if let Some(suffix) = argv.get(1) {
        if !suffix.is_empty() && out.len() > suffix.len() && out.ends_with(suffix.as_str()) {
            out.truncate(out.len() - suffix.len());
        }
    }
    Some(out)
}
fn __sh_sink(b: &[u8]) {
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); }
}

fn main() -> std::process::ExitCode {
    let __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);
    print!("=== Basic Command Substitution ===\n");
    println!("Current date: {}", __sh_capture_rc_argv(&["date", "+%Y"]));
    println!("Current directory: {}", match __sh_basename_args(&vec![__sh_split_words(&{
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    {if !__SH_ARITH_WORD_FAIL.swap(false, Ordering::Relaxed){__sh_sink((std::env::current_dir().map(|p| p.display().to_string()).unwrap_or_default()).as_bytes());
        __sh_sink(b"\n");
        }};
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
}).join(" ")]) { Some(__sh_ch) => {  __sh_ch } None => {  String::new() } });
    let current_date = __sh_capture_rc_argv(&["date", "+%Y%m"]);
    let current_dir = match __sh_basename_args(&vec![__sh_split_words(&{
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    {if !__SH_ARITH_WORD_FAIL.swap(false, Ordering::Relaxed){__sh_sink((std::env::current_dir().map(|p| p.display().to_string()).unwrap_or_default()).as_bytes());
        __sh_sink(b"\n");
        }};
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
}).join(" ")]) { Some(__sh_ch) => {  __sh_ch } None => {  String::new() } };
    println!("Stored date: {}", current_date);
    println!("Stored directory: {}", current_dir);
    print!("=== Basic Command Substitution Complete ===\n");
    std::process::ExitCode::SUCCESS
}
