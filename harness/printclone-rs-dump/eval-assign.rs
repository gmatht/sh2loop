#![allow(non_upper_case_globals)]
use std::cell::{Cell, RefCell};

thread_local! {
static __SHV_x: Cell<i64> = const { Cell::new(0) };
static __SHV_y: RefCell<String> = const { RefCell::new(String::new()) };
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    shv!(__SHV_x, |v| v.set(5));
    shv!(__SHV_y, |v| *v.borrow_mut() = format!("{}+1", shv!(__SHV_x, |v| v.get()).to_string()));
    println!("y={}", shv!(__SHV_y, |v| v.borrow().clone()));
    std::process::ExitCode::SUCCESS
}
