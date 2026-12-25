#![allow(non_upper_case_globals)]
use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};
use std::cell::RefCell;

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

static __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);
static __SH_RET: Mutex<String> = Mutex::new(String::new());

thread_local! {
static __SHV_n: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_primes: RefCell<Vec<String>> = const { RefCell::new(Vec::new()) };
static __SHV_z: RefCell<Vec<String>> = const { RefCell::new(Vec::new()) };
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

fn __sh_split_words(s: &str) -> Vec<String> {
    s.split(|c: char| c == ' ' || c == '\t' || c == '\n').filter(|w| !w.is_empty()).map(str::to_string).collect()
}

fn __sh_ret_rc(v: &str) -> i32 {
    match v.trim().parse::<i64>() { Ok(n) => (n & 0xff) as i32, Err(_) => 255 }
}

fn __sh_sink(b: &[u8]) {
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

fn __sh_num_of(s: &str) -> i64 {
    s.trim().parse::<i64>().unwrap_or(0)
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    let mut y = String::new();
    let __sh_arith_value4 = ({ let __sh_value = __sh_num_of(&y) + 2; y = ((__sh_num_of(&y) + 2)).to_string(); __sh_value }).to_string();
    { let __sh_value = __sh_arith_value4; let __sh_num = __sh_num_of(&__sh_value); let _ = if __sh_num != 0 { 0 } else { 1 }; __sh_value };
    shv!(__SHV_z, |v| { let mut b = v.borrow_mut(); for __sh_word in vec!["a".to_string(), "b".to_string()] { b.push(__sh_word); } });
    let __sh_arith_value5 = ({ let __sh_value = __sh_num_of(&shv!(__SHV_z, |v| v.borrow().get(0 as usize).cloned().unwrap_or_default())) + __sh_num_of(&(shv!(__SHV_primes, |v| v.borrow().clone()).join(" "))); { let __sh_piece = ((__sh_num_of(&shv!(__SHV_z, |v| v.borrow().get(0 as usize).cloned().unwrap_or_default())) + __sh_num_of(&(shv!(__SHV_primes, |v| v.borrow().clone()).join(" "))))).to_string(); shv!(__SHV_z, |v| { let mut b = v.borrow_mut(); let i = 0 as usize; if b.len() <= i { b.resize(i + 1, String::new()); } b[i] = __sh_piece; }); } __sh_value }).to_string();
    { let __sh_value = __sh_arith_value5; let __sh_num = __sh_num_of(&__sh_value); let _ = if __sh_num != 0 { 0 } else { 1 }; __sh_value };
    print!("=== Prime Number Generator (first 1000 primes) ===\n");
    print!("Finding first 100 prime numbers...\n");
    print!("This may take a while...\n");
    shv!(__SHV_primes, |v| *v.borrow_mut() = vec!["2".to_string()]);
    let mut count = 1;
    let mut candidate = 3;
    while count < 100 {
        if { let __sh_operand: Vec<String> = __sh_split_words(&candidate.to_string()); is_prime(__sh_operand.get(0).cloned().unwrap_or_default()); (0) == 0 } {
            shv!(__SHV_primes, |v| { let mut b = v.borrow_mut(); for __sh_word in __sh_split_words(&candidate.to_string()) { b.push(__sh_word); } });
            count = count + 1;
            if (count % 10) == 0 {
                println!("Found {} primes so far...", count);
            }
        }
        candidate = candidate + 2;
    }
    println!();
    print!("First 1000 prime numbers found!\n");
    println!("Count: {}", (shv!(__SHV_primes, |v| v.borrow().len() as i64)).to_string());
    println!("First 10: {}", { let __sh_value = shv!(__SHV_primes, |v| v.borrow().clone()); __sh_value[0.min(__sh_value.len())..10.min(__sh_value.len())].join(" ") });
    println!("Last 10: {}", { let __sh_rev: Vec<String> = shv!(__SHV_primes, |v| v.borrow().clone()); __sh_rev.iter().rev().take(10).rev().cloned().collect::<Vec<String>>().join(" ") });
    print!("Prime number generation complete!\n");
    std::process::ExitCode::SUCCESS
}

#[allow(dead_code)]
fn is_prime(p0: String) {
    let __sh_loc_n: std::cell::RefCell<Option<String>> = std::cell::RefCell::new(None);
    shv!(__SHV_n, |v| *v.borrow_mut() = format!("{}", p0.clone()));
        if shv!(__SHV_n, |v| __sh_num_of(&v.borrow())) < 2 {
        let __sh_value = "1".to_string(); *__SH_RET.lock().unwrap() = __sh_value.clone(); let _ = __sh_ret_rc(&__sh_value);
        if let Some(__sh_loc) = __sh_loc_n.take() { shv!(__SHV_n, |v| *v.borrow_mut() = __sh_loc); }
        return;
    } else {
            }
    if shv!(__SHV_n, |v| __sh_num_of(&v.borrow())) == 2 {
        let __sh_value = "0".to_string(); *__SH_RET.lock().unwrap() = __sh_value.clone(); let _ = __sh_ret_rc(&__sh_value);
        if let Some(__sh_loc) = __sh_loc_n.take() { shv!(__SHV_n, |v| *v.borrow_mut() = __sh_loc); }
        return;
    } else {
            }
    if (shv!(__SHV_n, |v| __sh_num_of(&v.borrow())) % 2i64) == 0 {
        let __sh_value = "1".to_string(); *__SH_RET.lock().unwrap() = __sh_value.clone(); let _ = __sh_ret_rc(&__sh_value);
        if let Some(__sh_loc) = __sh_loc_n.take() { shv!(__SHV_n, |v| *v.borrow_mut() = __sh_loc); }
        return;
    } else {
            }
    let sqrt_n = __sh_split_words(&{
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf8: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    {if !__SH_ARITH_WORD_FAIL.swap(false, Ordering::Relaxed){__sh_sink((format!("sqrt({})", shv!(__SHV_n, |v| v.borrow().clone()))).as_bytes());__sh_sink(b"\n");}};
        __sh_pbuf8 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    let _ = {let mut c = std::process::Command::new("bash"); c.args(["-c", "'bc'"]); let (out, rc) = __sh_exec_child(c, Some(&__sh_pbuf8)); __sh_sink(&out); rc};
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
}).join(" ");
    let mut i = 3;
        let mut __sh_while_ran10 = false;
    let mut __sh_while_last11 = 0;
    while i <= __sh_num_of(&sqrt_n) {
        __sh_while_ran10 = true;
        if __sh_num_of(&(shv!(__SHV_n, |v| __sh_num_of(&v.borrow())) % i).to_string()) == 0 {
            let __sh_value = "1".to_string(); *__SH_RET.lock().unwrap() = __sh_value.clone(); let _ = __sh_ret_rc(&__sh_value);
            if let Some(__sh_loc) = __sh_loc_n.take() { shv!(__SHV_n, |v| *v.borrow_mut() = __sh_loc); }
            return;
        } else {
                    }
        i = i + 2;
        __sh_while_last11 = (0);
    }
    if !__sh_while_ran10 {  } else {  }
    let __sh_value = "0".to_string(); *__SH_RET.lock().unwrap() = __sh_value.clone(); let _ = __sh_ret_rc(&__sh_value);
    if let Some(__sh_loc) = __sh_loc_n.take() { shv!(__SHV_n, |v| *v.borrow_mut() = __sh_loc); }
    return;
}
