#![allow(non_upper_case_globals)]
use std::cell::RefCell;

thread_local! {
static __SHV_first_half: RefCell<Vec<String>> = const { RefCell::new(Vec::new()) };
static __SHV_last_half: RefCell<Vec<String>> = const { RefCell::new(Vec::new()) };
static __SHV_middle: RefCell<Vec<String>> = const { RefCell::new(Vec::new()) };
static __SHV_numbers: RefCell<Vec<i64>> = const { RefCell::new(Vec::new()) };
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    shv!(__SHV_numbers, |v| *v.borrow_mut() = vec![1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
    shv!(__SHV_middle, |v| *v.borrow_mut() = vec![{ let __sh_value = shv!(__SHV_numbers, |v| v.borrow().iter().map(|n| n.to_string()).collect::<Vec<String>>()); __sh_value[3.min(__sh_value.len())..7.min(__sh_value.len())].join(" ") }]);
    shv!(__SHV_first_half, |v| *v.borrow_mut() = vec![{ let __sh_value = shv!(__SHV_numbers, |v| v.borrow().iter().map(|n| n.to_string()).collect::<Vec<String>>()); __sh_value[0.min(__sh_value.len())..5.min(__sh_value.len())].join(" ") }]);
    shv!(__SHV_last_half, |v| *v.borrow_mut() = vec![shv!(__SHV_numbers, |v| v.borrow().iter().map(|n| n.to_string()).collect::<Vec<String>>()).get(5..).unwrap_or(&[]).join(" ")]);
    println!("Middle: {}", shv!(__SHV_middle, |v| v.borrow().clone()).join(" "));
    println!("First half: {}", shv!(__SHV_first_half, |v| v.borrow().clone()).join(" "));
    println!("Last half: {}", shv!(__SHV_last_half, |v| v.borrow().clone()).join(" "));
    std::process::ExitCode::SUCCESS
}
