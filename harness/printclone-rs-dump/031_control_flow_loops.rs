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
    for __sh_lv1 in [1, 2, 3, 4, 5] {
        shv!(__SHV_i, |v| v.set(__sh_lv1));
        println!("Number: {}", __sh_lv1);
    }
    for __sh_w2 in [1, 2, 3] {
        shv!(__SHV_i, |v| v.set(__sh_w2));
        shv!(__SHV_j, |v| v.set(shv!(__SHV_j, |v| v.get()) + 1));
    }
    { let __sh_w = [__sh_split_words(&shv!(__SHV_j, |v| v.get()).to_string())].concat(); if !__sh_w.is_empty() { print!("{}", __sh_w.join(" ")); } println!(); }
    shv!(__SHV_i, |v| v.set(0));
    let mut __sh_while_ran3 = false;
    let mut __sh_while_last4 = 0;
    while shv!(__SHV_i, |v| v.get()) < 10 {
        __sh_while_ran3 = true;
        println!("Counter: {}", shv!(__SHV_i, |v| v.get()));
        shv!(__SHV_i, |v| v.set(shv!(__SHV_i, |v| v.get()) + 1));
        __sh_while_last4 = (0);
    }
    std::process::ExitCode::from((if !__sh_while_ran3 { (0) } else { (__sh_while_last4) }) as u8)
}
