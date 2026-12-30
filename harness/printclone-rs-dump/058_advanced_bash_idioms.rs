#![allow(non_upper_case_globals)]
use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};
use std::cell::{Cell, RefCell};
use std::collections::BTreeMap;

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

static __SH_ARITH_ERR: AtomicBool = AtomicBool::new(false);
static __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);

thread_local! {
static __SHV_i: Cell<i64> = const { Cell::new(0) };
static __SHV_j: Cell<i64> = const { Cell::new(0) };
static __SHV_letters: RefCell<Vec<String>> = const { RefCell::new(Vec::new()) };
static __SHV_matrix: RefCell<BTreeMap<String, String>> = const { RefCell::new(BTreeMap::new()) };
static __SHV_numbers: RefCell<Vec<String>> = const { RefCell::new(Vec::new()) };
static __SHV_value: RefCell<String> = const { RefCell::new(String::new()) };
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

fn __sh_spawn(cmd: &str, input: Option<&[u8]>) -> i32 {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]);
    let (out, rc) = __sh_exec_child(c, input);
    __sh_sink(&out);
    rc
}

fn __sh_regex(text: &str, pat: &str, flags: &str) -> Option<bool> {
    let pat = if flags.contains('i') { format!("(?i){pat}") } else { pat.to_string() };
    match regex::Regex::new(&pat) {
        Ok(re) => Some(re.is_match(text)),
        Err(_) => None,
    }
}

fn __sh_div(a: i64, b: i64) -> i64 {
    if b == 0 { __SH_ARITH_ERR.store(true, Ordering::Relaxed); 0 } else { a / b }
}

fn __sh_mod(a: i64, b: i64) -> i64 {
    if b == 0 { __SH_ARITH_ERR.store(true, Ordering::Relaxed); 0 } else { a % b }
}

fn __sh_dirname_args(argv: &[String]) -> Option<String> {
    if argv.is_empty() {
        eprintln!("dirname: missing operand\nTry 'dirname --help' for more information.");
        return None;
    }
    let mut out: Vec<String> = Vec::new();
    for p in argv {
        if p.is_empty() {
            out.push(".".to_string());
            continue;
        }
        let t = p.trim_end_matches('/');
        if t.is_empty() {
            out.push("/".to_string());
            continue;
        }
        out.push(match t.rfind('/') {
            None => ".".to_string(),
            Some(i) => {
                let d = t[..i].trim_end_matches('/');
                if d.is_empty() { "/".to_string() } else { d.to_string() }
            }
        });
    }
    Some(out.join("\n"))
}

fn __sh_sink(b: &[u8]) {
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); }
}

fn __sh_cutat(s: &str, d: &str, head: bool) -> String {
    match s.find(d) { Some(i) => if head { s[..i].to_string() } else { s[i + d.len()..].to_string() }, None => s.to_string() }
}

fn __sh_cutat_last(s: &str, d: &str, head: bool) -> String {
    match s.rfind(d) { Some(i) => if head { s[..i].to_string() } else { s[i + d.len()..].to_string() }, None => s.to_string() }
}

fn __sh_num_of(s: &str) -> i64 {
    s.trim().parse::<i64>().unwrap_or(0)
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn __sh_arith_str_norc(v: String) -> String {
    if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { String::new() } else { v }
}

fn main() -> std::process::ExitCode {
    let mut a = 0i64;
    let mut b = 0i64;
    let mut c = 0i64;
    let file_info: String;
    let result: String;
    print!("=== Advanced Bash Idioms Examples ===\n");
    println!();
    print!("1. Nested loops with conditional logic and array manipulation:\n");
    shv!(__SHV_numbers, |v| *v.borrow_mut() = vec!["1".to_string(), "2".to_string(), "3".to_string(), "4".to_string(), "5".to_string()]);
    shv!(__SHV_letters, |v| *v.borrow_mut() = vec!["a".to_string(), "b".to_string(), "c".to_string(), "d".to_string(), "e".to_string()]);
    for num in ["1", "2", "3", "4", "5"] {
        for letter in ["a", "b", "c", "d", "e"] {
            if (__sh_num_of(num) > 3) && (letter != "c") {
                println!("  Number {} with letter {} (filtered)", num, letter);
            }
        }
    }
    println!();
    print!("2. Function with nested case statements and parameter expansion:\n");
    process_data("string".to_string(), "Hello".to_string());
    process_data("string".to_string(), "Bye".to_string());
    process_data("number".to_string(), "42".to_string());
    process_data("number".to_string(), "17".to_string());
    println!();
    print!("3. Complex conditional with command substitution and arithmetic:\n");
    let file_count = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf2: Vec<u8> = Vec::new();
    let _ = __sh_spawn(&format!("{}|{}", "'find' '.' '-maxdepth' '1' '-type' 'f'", "'wc' '-l'"),Some(&__sh_pbuf2)); 
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    let dir_count = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf3: Vec<u8> = Vec::new();
    let _ = __sh_spawn(&format!("{}|{}", "'find' '.' '-maxdepth' '1' '-type' 'd'", "'wc' '-l'"),Some(&__sh_pbuf3)); 
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    if (__sh_num_of(&file_count) > 0) && (__sh_num_of(&dir_count) > 1) {
        if __sh_num_of(&file_count) > __sh_num_of(&dir_count) {
            println!("  More files ({}) than directories ({})", file_count, dir_count);
        } else {
            if __sh_num_of(&file_count) == __sh_num_of(&dir_count) {
                println!("  Equal count: {} files and {} directories", file_count, dir_count);
            } else {
                println!("  More directories ({}) than files ({})", dir_count, file_count);
            }
        }
    } else {
        print!("  Insufficient items for comparison\n");
    }
    println!();
    print!("4. Nested here-documents with parameter expansion:\n");
    let _ = "admin".to_string();
    let _ = "localhost".to_string();
    let _ = 22;
    print!("    SSH Configuration:\n    $(cat <<'INNER'\n        User: $user\n        Host: $host\n        Port: $port\n        Status: $(ping -c 1 $host >/dev/null 2>&1 && echo \"Online\" || echo \"Offline\")\nINNER\n    )\n");
    println!();
    print!("5. Array processing with nested loops and conditional logic:\n");
    shv!(__SHV_matrix, |v| { v.borrow_mut().insert("0,0".to_string(), "1".to_string()); });
    shv!(__SHV_matrix, |v| { v.borrow_mut().insert("0,1".to_string(), "2".to_string()); });
    shv!(__SHV_matrix, |v| { v.borrow_mut().insert("0,2".to_string(), "3".to_string()); });
    shv!(__SHV_matrix, |v| { v.borrow_mut().insert("1,0".to_string(), "4".to_string()); });
    shv!(__SHV_matrix, |v| { v.borrow_mut().insert("1,1".to_string(), "5".to_string()); });
    shv!(__SHV_matrix, |v| { v.borrow_mut().insert("1,2".to_string(), "6".to_string()); });
    shv!(__SHV_matrix, |v| { v.borrow_mut().insert("2,0".to_string(), "7".to_string()); });
    shv!(__SHV_matrix, |v| { v.borrow_mut().insert("2,1".to_string(), "8".to_string()); });
    shv!(__SHV_matrix, |v| { v.borrow_mut().insert("2,2".to_string(), "9".to_string()); });
    for __sh_w4 in [0, 1, 2] {
        shv!(__SHV_i, |v| v.set(__sh_w4));
        for __sh_w5 in [0, 1, 2] {
            shv!(__SHV_j, |v| v.set(__sh_w5));
            shv!(__SHV_value, |v| *v.borrow_mut() = shv!(__SHV_matrix, |v| v.borrow().get(&format!("{},{}", shv!(__SHV_i, |v| v.get()).to_string(), shv!(__SHV_j, |v| v.get()).to_string())).cloned().unwrap_or_default()));
                        if shv!(__SHV_value, |v| __sh_num_of(&v.borrow())) > 5 {
                print!("  [{}] ", shv!(__SHV_value, |v| v.borrow().clone()));
                            } else {
                print!("  {} ", shv!(__SHV_value, |v| v.borrow().clone()));
                            }
        }
        println!();
            }
    println!();
    print!("6. Process substitution with nested commands and error handling:\n");
    println!("  First word: {}", __sh_cutat(&(std::env::var("test_string").unwrap_or_default()), " ", true));
    println!("  Last word: {}", __sh_cutat_last(&(std::env::var("test_string").unwrap_or_default()), " ", false));
    println!("  Middle: {}", __sh_cutat(&(std::env::var("test_string").unwrap_or_default()), " ", false));
    println!("  Middle: {}", __sh_cutat_last(&(std::env::var("test_string").unwrap_or_default()), " ", true));
    println!("  Uppercase: {}", std::env::var("test_string").unwrap_or_default().to_uppercase());
    println!("  Lowercase: {}", std::env::var("test_string").unwrap_or_default().to_lowercase());
    println!("  Capitalize: {}", { let __s = std::env::var("test_string").unwrap_or_default();
    let mut it = __s.chars();
    it.next().map(|c| c.to_uppercase().collect::<String>() + it.as_str()).unwrap_or_default() });
    println!();
    print!("11. Complex arithmetic with nested expressions:\n");
    a = 10;
    b = 5;
    c = 3;
    result = __sh_arith_str_norc(((((a + b) * c) - __sh_div(__sh_mod(a,b),c))).to_string());
    print!("  Expression: (a + b) * c - (a % b) / c\n");
    println!("  Values: a={}, b={}, c={}", a, b, c);
    println!("  Result: {}", result);
    if ((a > b) && (b < c)) || ((a % 2) == 0) {
        print!("  Complex condition met: a > b AND (b < c OR a is even)\n");
    }
    println!();
    print!("12. Nested command substitution with error handling:\n");
    println!("  Current directory: {}", {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_print_words(&[vec![std::env::current_dir().map(|p| p.display().to_string()).unwrap_or_default()]], true);
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
});
    println!("  Parent directory: {}", match __sh_dirname_args(&vec![{
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_print_words(&[vec![std::env::current_dir().map(|p| p.display().to_string()).unwrap_or_default()]], true);
        let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
}]) { Some(__sh_ch) => {  __sh_ch } None => {  String::new() } });
    println!("  Home directory: {}", match __sh_dirname_args(&vec![match __sh_dirname_args(&vec![{
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_print_words(&[vec![std::env::current_dir().map(|p| p.display().to_string()).unwrap_or_default()]], true);
        let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
}]) { Some(__sh_ch) => {  __sh_ch } None => {  String::new() } }]) { Some(__sh_ch) => {  __sh_ch } None => {  String::new() } });
    file_info = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    { let __sh_buf = {
(__sh_spawn(&format!("{} 2> {}", "'stat' '-c' '%s %y' 'nonexistent_file'", (format!("'{}'", ("/dev/null").replace('\'', "'\\''")))),None)) == 0
};  if !__sh_buf {
        __sh_sink("File not found\n".as_bytes());
    }
    }
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("  File info: {}", file_info);
    println!();
    print!("=== Advanced Bash Idioms Examples Complete ===\n");
    std::process::ExitCode::SUCCESS
}

#[allow(dead_code)]
fn process_data(p0: String, p1: String) {
    let __sh_loc_value: std::cell::RefCell<Option<String>> = std::cell::RefCell::new(None);
    let data_type = p0.clone();
    shv!(__SHV_value, |v| *v.borrow_mut() = p1.clone());
        if data_type.clone() == "string" {
        let __sh2_casesubj_0_ = format!("{}", shv!(__SHV_value, |v| v.borrow().clone()).to_lowercase());
                if (__sh2_casesubj_0_.clone() == "hello") || (__sh2_casesubj_0_.clone() == "hi") {
            __sh_print_words(&[vec![format!("  Greeting detected: {}", shv!(__SHV_value, |v| v.borrow().clone()))]], true);
                    } else if (__sh2_casesubj_0_.clone() == "bye") || (__sh2_casesubj_0_.clone() == "goodbye") {
            __sh_print_words(&[vec![format!("  Farewell detected: {}", shv!(__SHV_value, |v| v.borrow().clone()))]], true);
                    } else {
            __sh_print_words(&[vec![format!("  Unknown string: {}", shv!(__SHV_value, |v| v.borrow().clone()))]], true);
                    }
    } else if data_type.clone() == "number" {
        if { let __sh_mapped = __sh_regex(&shv!(__SHV_value, |v| v.borrow().clone()).to_string(), "^[0-9]+$", ""); match __sh_mapped { Some(__sh_mapped) => __sh_mapped, None => {  false } } } {
            if (shv!(__SHV_value, |v| __sh_num_of(&v.borrow())) % 2i64) == 0 {
                __sh_print_words(&[vec![format!("  Even number: {}", shv!(__SHV_value, |v| v.borrow().clone()))]], true);
                            } else {
                __sh_print_words(&[vec![format!("  Odd number: {}", shv!(__SHV_value, |v| v.borrow().clone()))]], true);
                            }
        } else {
            __sh_print_words(&[vec![format!("  Invalid number: {}", shv!(__SHV_value, |v| v.borrow().clone()))]], true);
                    }
    } else {
        __sh_print_words(&[vec![format!("  Unknown data type: {}", data_type)]], true);
            }
    if let Some(__sh_loc) = __sh_loc_value.take() { shv!(__SHV_value, |v| *v.borrow_mut() = __sh_loc); }
}
