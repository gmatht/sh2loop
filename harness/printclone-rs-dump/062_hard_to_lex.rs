#![allow(non_upper_case_globals)]
use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};
use std::cell::RefCell;

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

static __SH_ARITH_ERR: AtomicBool = AtomicBool::new(false);
static __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);

thread_local! {
static __SHV_array: RefCell<Vec<String>> = const { RefCell::new(Vec::new()) };
static __SHV_param1: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_result: RefCell<String> = const { RefCell::new(String::new()) };
}

fn __sh_print_words(ws: &[Vec<String>], nl: bool) {
    if __SH_ARITH_WORD_FAIL.swap(false, Ordering::Relaxed) { return; }
    let mut s = ws.iter().flatten().map(String::as_str).collect::<Vec<_>>().join(" ");
    if nl { s.push('\n'); }
    __sh_sink(s.as_bytes());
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

fn __sh_capture_rc(cmd: &str) -> String {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]).stdout(std::process::Stdio::piped());
    let (out, _) = __sh_exec_child(c, None);
    String::from_utf8_lossy(&out).trim_end_matches('\n').to_string()
}

fn __sh_split_words(s: &str) -> Vec<String> {
    s.split(|c: char| c == ' ' || c == '\t' || c == '\n').filter(|w| !w.is_empty()).map(str::to_string).collect()
}

fn __sh_arith_str(v: String) -> String {
    let f = __SH_ARITH_ERR.swap(false, Ordering::Relaxed);
        if f { String::new() } else { v }
}

fn __sh_sink(b: &[u8]) {
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

fn __sh_cutat(s: &str, d: &str, head: bool) -> String {
    match s.find(d) { Some(i) => if head { s[..i].to_string() } else { s[i + d.len()..].to_string() }, None => s.to_string() }
}

fn __sh_cutat_last(s: &str, d: &str, head: bool) -> String {
    match s.rfind(d) { Some(i) => if head { s[..i].to_string() } else { s[i + d.len()..].to_string() }, None => s.to_string() }
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    let __sh_arg = |i: usize| std::env::args().nth(i + 1).unwrap_or_default();
    print!("Testing ambiguous operators...\n");
    shv!(__SHV_result, |v| *v.borrow_mut() = __sh_arith_str((512).to_string()));
    println!("2**3**2 = {}", shv!(__SHV_result, |v| v.borrow().clone()));
    print!("Testing complex parameter expansions...\n");
    let complex_var = "hello world".to_string();
    println!("{}", __sh_cutat(&(complex_var.clone()), "o", false));
    println!("{}", __sh_cutat_last(&(complex_var.clone()), "o", false));
    println!("{}", __sh_cutat_last(&(complex_var.clone()), "o", true));
    println!("{}", __sh_cutat(&(complex_var.clone()), "o", true));
    print!("Testing complex here-documents...\n");
    print!(r#"This is a test line
This is not a test line
This is another test line
"#);
    print!("Testing nested arithmetic...\n");
    shv!(__SHV_result, |v| *v.borrow_mut() = __sh_arith_str((40).to_string()));
    println!("Complex arithmetic: {}", shv!(__SHV_result, |v| v.borrow().clone()));
    print!("Testing nested command substitution...\n");
    println!("Current dir: {}", { let __sh_value = std::env::var("PWD").unwrap_or_default(); if __sh_value.is_empty() { format!("{}", __sh_capture_rc(&"pwd")) } else { __sh_value.to_string() } });
    println!("User: {}", { let __sh_value = std::env::var("USER").unwrap_or_default(); if __sh_value.is_empty() { format!("{}", __sh_capture_rc(&"whoami")) } else { __sh_value.to_string() } });
    print!("Testing process substitution...\n");
    print!("Testing complex brace expansion...\n");
    print!("a1x a1y a1z a2x a2y a2z a3x a3y a3z b1x b1y b1z b2x b2y b2z b3x b3y b3z c1x c1y c1z c2x c2y c2z c3x c3y c3z\n");
    print!("Testing simple case patterns...\n");
    if __sh_arg(0) == "test" {
        print!("Matched test\n");
    } else {
        print!("Default case\n");
    }
    print!("Testing simple pipeline...\n");
    let __sh_pbuf2: Vec<u8> = Vec::new();
    let _ = {let mut c = std::process::Command::new("bash");
    c.args(["-c", &format!("{}|{}", format!("{}|{}", "'ls' '-l' '-a'", "'grep' '^d'"), "'head' '-5'")]);
    let (out, rc) = __sh_exec_child(c, Some(&__sh_pbuf2));
    __sh_sink(&out);
    rc}; 
    print!("Testing mixed arithmetic...\n");
    shv!(__SHV_result, |v| *v.borrow_mut() = __sh_arith_str((776).to_string()));
    println!("Mixed base result: {}", shv!(__SHV_result, |v| v.borrow().clone()));
    print!("Testing complex string interpolation...\n");
    let message = format!("Hello, {}! Your home is {}", { let __sh_value = std::env::var("USER").unwrap_or_default(); if __sh_value.is_empty() { format!("{}", __sh_capture_rc(&"whoami")) } else { __sh_value.to_string() } }, { let __sh_value = std::env::var("HOME").unwrap_or_default(); if __sh_value.is_empty() { format!("{}", __sh_capture_rc(&"echo ~")) } else { __sh_value.to_string() } });
    println!("{}", message);
    print!("Testing simple test expressions...\n");
    if std::path::Path::new("file.txt").is_file() {
        print!("File exists\n");
    } else {
        print!("File does not exist\n");
    }
    print!("Testing complex array operations...\n");
    shv!(__SHV_array, |v| *v.borrow_mut() = vec!["item1".to_string(), "item2".to_string(), "item3".to_string()]);
    shv!(__SHV_array, |v| { let mut b = v.borrow_mut(); for __sh_word in vec!["item4".to_string()] { b.push(__sh_word); } });
    println!("Array: {}", shv!(__SHV_array, |v| v.borrow().clone()).join(" "));
    println!("Length: {}", (shv!(__SHV_array, |v| v.borrow().len() as i64)).to_string());
    println!("First item: {}", { let __sh_idx = 0; let __sh_num = shv!(__SHV_array, |v| v.borrow().len()) as i64; let __sh_pos = if __sh_idx < 0 { __sh_num + __sh_idx } else { __sh_idx }; if __sh_pos >= 0 && __sh_pos < __sh_num { shv!(__SHV_array, |v| v.borrow()[__sh_pos as usize].clone()) } else { String::new() } });
    complex_function("test\"quote".to_string(), "second_param".to_string(), "third\"param".to_string());
    test_locals("hello".to_string(), "world".to_string());
    std::process::ExitCode::from((0) as u8)
}

#[allow(dead_code)]
fn complex_function(p0: String, p1: String, p2: String) {
    let __sh_loc_param1: std::cell::RefCell<Option<String>> = std::cell::RefCell::new(None);
    let __sh_loc_result: std::cell::RefCell<Option<String>> = std::cell::RefCell::new(None);
    shv!(__SHV_param1, |v| *v.borrow_mut() = p0.clone());
    let param2 = { let __sh_value = p1.clone(); if __sh_value.is_empty() { "default".to_string() } else { __sh_value.to_string() } };
    let param3 = p2.clone().replace("\"", "\\\"");
    __sh_print_words(&[vec![format!("Param1: {}", shv!(__SHV_param1, |v| v.borrow().clone()))]], true);
    __sh_print_words(&[vec![format!("Param2: {}", param2)]], true);
    __sh_print_words(&[vec![format!("Param3: {}", param3)]], true);
        shv!(__SHV_result, |v| *v.borrow_mut() = __sh_split_words(&{
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf3: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_print_words(&[vec![shv!(__SHV_param1, |v| v.borrow().clone())]], true);
        __sh_pbuf3 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    let _ = {let mut c = std::process::Command::new((&["sed", "s/old/new/g"])[0]); c.args(&(&["sed", "s/old/new/g"])[1..]); let (out, rc) = __sh_exec_child(c, Some(&__sh_pbuf3)); __sh_sink(&out); rc};
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
}).join(" "));
    __sh_print_words(&[vec![format!("Result: {}", shv!(__SHV_result, |v| v.borrow().clone()))]], true);
        if let Some(__sh_loc) = __sh_loc_param1.take() { shv!(__SHV_param1, |v| *v.borrow_mut() = __sh_loc); }
    if let Some(__sh_loc) = __sh_loc_result.take() { shv!(__SHV_result, |v| *v.borrow_mut() = __sh_loc); }
}

#[allow(dead_code)]
fn test_locals(p0: String, p1: String) {
    let var1 = p0.clone();
    let var2 = { let __sh_value = p1.clone(); if __sh_value.is_empty() { "default_value".to_string() } else { __sh_value.to_string() } };
    let var3 = var1.clone().chars().map(|__sh_ch| match "abcdefghijklmnopqrstuvwxyz".chars().position(|__sh_from_ch| __sh_from_ch == __sh_ch) { Some(i) => "ABCDEFGHIJKLMNOPQRSTUVWXYZ".chars().nth(i.min(25)).unwrap_or(__sh_ch), None => __sh_ch }).collect::<String>();
    __sh_print_words(&[vec![format!("Var1: {}", var1)]], true);
    __sh_print_words(&[vec![format!("Var2: {}", var2)]], true);
    __sh_print_words(&[vec![format!("Var3: {}", var3)]], true);
    }
