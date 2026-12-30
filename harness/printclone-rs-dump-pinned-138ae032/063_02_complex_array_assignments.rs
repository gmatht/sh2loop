#![allow(non_upper_case_globals)]
use std::sync::atomic::{AtomicBool, Ordering};
use std::cell::RefCell;
use std::collections::BTreeMap;

static __SH_ARITH_ERR: AtomicBool = AtomicBool::new(false);

thread_local! {
static __SHV_array: RefCell<Vec<String>> = const { RefCell::new(Vec::new()) };
static __SHV_matrix: RefCell<BTreeMap<String, String>> = const { RefCell::new(BTreeMap::new()) };
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn __sh_arith_str_norc(v: String) -> String {
    if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { String::new() } else { v }
}

fn main() -> std::process::ExitCode {
    let index = 0i64;
    let x = 0i64;
    let y = 0i64;
    let z = 0i64;
    shv!(__SHV_matrix, |v| { v.borrow_mut().insert("0,0".to_string(), __sh_arith_str_norc((((x + y) * z)).to_string())); });
    shv!(__SHV_matrix, |v| { v.borrow_mut().insert("1,1".to_string(), shv!(__SHV_array, |v| v.borrow().get(index as usize).cloned().unwrap_or_default())); });
    shv!(__SHV_matrix, |v| { v.borrow_mut().insert("2,2".to_string(), String::new()); });
    shv!(__SHV_matrix, |v| { v.borrow_mut().insert("3,3".to_string(), shv!(__SHV_array, |v| v.borrow().len().to_string())); });
    print!("Matrix assignments completed\n");
    std::process::ExitCode::SUCCESS
}
