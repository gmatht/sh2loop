use std::sync::atomic::{AtomicBool, Ordering};
use std::cell::Cell;

static __SH_ARITH_ERR: AtomicBool = AtomicBool::new(false);

thread_local! { #[allow(non_upper_case_globals)] static __SHV_i: Cell<i64> = const { Cell::new(0) }; }

fn __sh_split_words(s: &str) -> Vec<String> {
    s.split(|c: char| c == ' ' || c == '\t' || c == '\n').filter(|w| !w.is_empty()).map(str::to_string).collect()
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    let __sh_arith_value0 = { let __sh_value = shv!(__SHV_i, |v| v.get()) + 1; shv!(__SHV_i, |v| v.set(__sh_value)); __sh_value };
    let __sh_num1 = if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { 0 } else { __sh_arith_value0 };
    let _ = if __sh_num1 != 0 { 0 } else { 1 }; 
    { let __sh_w = [__sh_split_words(&shv!(__SHV_i, |v| v.get()).to_string())].concat(); if !__sh_w.is_empty() { print!("{}", __sh_w.join(" ")); } println!(); }
    std::process::ExitCode::SUCCESS
}
