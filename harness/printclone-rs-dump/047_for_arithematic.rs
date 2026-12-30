#![allow(non_upper_case_globals)]
use std::cell::RefCell;

thread_local! {
static __SHV_i: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_j: RefCell<String> = const { RefCell::new(String::new()) };
}

fn __sh_split_words(s: &str) -> Vec<String> {
    s.split(|c: char| c == ' ' || c == '\t' || c == '\n').filter(|w| !w.is_empty()).map(str::to_string).collect()
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    shv!(__SHV_j, |v| *v.borrow_mut() = "1".to_string());
    for __sh_w0 in ["1", "2", "3", "4", "5"] {
        shv!(__SHV_i, |v| *v.borrow_mut() = __sh_w0.to_string());
        shv!(__SHV_j, |v| *v.borrow_mut() = (shv!(__SHV_j, |v| v.borrow().trim().parse::<i64>().unwrap_or(0)) * shv!(__SHV_i, |v| v.borrow().trim().parse::<i64>().unwrap_or(0))).to_string());
    }
    { let __sh_w = [__sh_split_words(&shv!(__SHV_j, |v| v.borrow().clone()))].concat(); if !__sh_w.is_empty() { print!("{}", __sh_w.join(" ")); } println!(); }
    std::process::ExitCode::SUCCESS
}
