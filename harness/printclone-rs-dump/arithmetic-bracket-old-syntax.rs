#![allow(non_upper_case_globals)]
use std::cell::Cell;

thread_local! {
static __SHV_i: Cell<i64> = const { Cell::new(0) };
static __SHV_j: Cell<i64> = const { Cell::new(0) };
}

fn __sh_split_words(s: &str) -> Vec<String> {
    s.split(|c: char| c == ' ' || c == '\t' || c == '\n').filter(|w| !w.is_empty()).map(str::to_string).collect()
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    shv!(__SHV_i, |v| v.set(0));
    shv!(__SHV_i, |v| v.set(shv!(__SHV_i, |v| v.get()) + 1));
    shv!(__SHV_j, |v| v.set(shv!(__SHV_j, |v| v.get()) + 1));
    { let __sh_w = [__sh_split_words(&shv!(__SHV_i, |v| v.get()).to_string()), __sh_split_words(&shv!(__SHV_j, |v| v.get()).to_string())].concat(); if !__sh_w.is_empty() { print!("{}", __sh_w.join(" ")); } println!(); }
    std::process::ExitCode::SUCCESS
}
