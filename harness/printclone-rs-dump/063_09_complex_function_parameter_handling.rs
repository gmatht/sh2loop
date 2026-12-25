#![allow(non_upper_case_globals)]
use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};
use std::cell::{Cell, RefCell};
use std::collections::BTreeMap;


static __SH_ARITH_ERR: AtomicBool = AtomicBool::new(false);

static __SH_RET: Mutex<String> = Mutex::new(String::new());

thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
static __SHV___sh2_casesubj_0_: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_args: RefCell<Vec<String>> = const { RefCell::new(Vec::new()) };
static __SHV_flags: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_options: RefCell<BTreeMap<String, String>> = const { RefCell::new(BTreeMap::new()) };
}

fn __sh_substr(s: &str, off: i64, len: i64) -> String {
    let n = s.chars().count() as i64;
    let o = (if off < 0 { n + off } else { off }).clamp(0, n);
    let l = if len < 0 { (n + len).saturating_sub(o) } else { len };
    s.chars().skip(o as usize).take(l.clamp(0, n - o) as usize).collect()
}

fn __sh_ret_rc(v: &str) -> i32 {
    match v.trim().parse::<i64>() { Ok(n) => (n & 0xff) as i32, Err(_) => 255 }
}

fn __sh_aindex_slice(v: &[String], k: i64) -> String {
    let n = v.len() as i64;
    let p = if k < 0 { n + k } else { k };
    if p >= 0 && p < n { v[p as usize].clone() } else { String::new() }
}

fn main() -> std::process::ExitCode {
    println!("{}", { let __sh_operand: Vec<String> = vec!["--flag1".to_string(), "--option1=value1".to_string(), "-abc".to_string()]; complex_function(&__sh_operand) });
    std::process::ExitCode::SUCCESS
}

#[allow(dead_code)]
fn complex_function(__argv: &[String]) -> String {
    let __sh_loc_flags: std::cell::RefCell<Option<String>> = std::cell::RefCell::new(None);
    shv!(__SHV_args, |v| *v.borrow_mut() = __argv.to_vec());
    { let __words = Vec::<String>::new(); shv!(__SHV_options, |v| { let mut __sh_mapped = v.borrow_mut(); __sh_mapped.clear(); for __sh_word in __words { if let Some(rest) = __sh_word.strip_prefix('[') { if let Some(eq) = rest.find(']') { let __sh_key = rest[..eq].to_string(); let __sh_value = rest[eq + 2..].to_string(); __sh_mapped.insert(__sh_key, __sh_value); } } } }); }
    let mut i = 0;
    __SH_RC.set(0);
    let mut __sh_while_ran10 = false;
    let mut __sh_while_last11 = 0;
    while i < shv!(__SHV_args, |v| v.borrow().len() as i64) {
        __sh_while_ran10 = true;
        shv!(__SHV___sh2_casesubj_0_, |v| *v.borrow_mut() = format!("{}", { let __sh_k = i; shv!(__SHV_args, |v| __sh_aindex_slice(&v.borrow(), __sh_k)) }));
        __SH_RC.set(0);
        if shv!(__SHV___sh2_casesubj_0_, |v| v.borrow().clone()).starts_with("--") {
            let key = { let __sh_str: String = { let __sh_k = i; shv!(__SHV_args, |v| __sh_aindex_slice(&v.borrow(), __sh_k)) }.to_string(); if let Some(__sh_res) = __sh_str.strip_prefix("--") { __sh_res.to_string() } else { __sh_str } };
            let value = { let __sh_k = i + 1; shv!(__SHV_args, |v| __sh_aindex_slice(&v.borrow(), __sh_k)) };
            shv!(__SHV_options, |v| { v.borrow_mut().insert(format!("{}", key.to_string()), value.to_string()); });
            let __sh_arith_value12 = { i = i + 2; i };
            let __sh_num13 = if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { 0 } else { __sh_arith_value12 };
            __SH_RC.set(if __sh_num13 != 0 { 0 } else { 1 });
        } else if shv!(__SHV___sh2_casesubj_0_, |v| v.borrow().clone()).starts_with("-") {
            shv!(__SHV_flags, |v| *v.borrow_mut() = { let __sh_str: String = { let __sh_k = i; shv!(__SHV_args, |v| __sh_aindex_slice(&v.borrow(), __sh_k)) }.to_string(); if let Some(__sh_res) = __sh_str.strip_prefix("-") { __sh_res.to_string() } else { __sh_str } });
            let mut j = 0;
            __SH_RC.set(0);
            let mut __sh_while_ran14 = false;
            let mut __sh_while_last15 = 0;
            while j < shv!(__SHV_flags, |v| v.borrow().clone()).chars().count() as i64 {
                __sh_while_ran14 = true;
                shv!(__SHV_options, |v| { v.borrow_mut().insert(format!("{}", __sh_substr(&(shv!(__SHV_flags, |v| v.borrow().clone())), j, 1)), "true".to_string()); });
                let __sh_arith_value16 = { let __sh_out = j; j = j +1; __sh_out };
                let __sh_num17 = if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { 0 } else { __sh_arith_value16 };
                __sh_while_last15 = (if __sh_num17 != 0 { 0 } else { 1 });
            }
            if !__sh_while_ran14 { __SH_RC.set(0); } else { __SH_RC.set(__sh_while_last15); }
            let __sh_arith_value18 = { let __sh_out = i; i = i +1; __sh_out };
            let __sh_num19 = if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { 0 } else { __sh_arith_value18 };
            __SH_RC.set(if __sh_num19 != 0 { 0 } else { 1 });
        } else {
            __sh_while_last11 = (0);
            break;
        }
        __sh_while_last11 = __SH_RC.get();
    }
    if !__sh_while_ran10 { __SH_RC.set(0); } else { __SH_RC.set(__sh_while_last11); }
    let __sh_value = format!("Processed {} options", (shv!(__SHV_options, |v| v.borrow().len() as i64)).to_string()); *__SH_RET.lock().unwrap() = __sh_value.clone(); __SH_RC.set(__sh_ret_rc(&__sh_value));
    if let Some(__sh_loc) = __sh_loc_flags.take() { shv!(__SHV_flags, |v| *v.borrow_mut() = __sh_loc); }
    return __sh_value;
}
