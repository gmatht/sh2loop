
use std::cell::Cell;

thread_local! { #[allow(non_upper_case_globals)] static __SHV_outer_var: std::cell::RefCell<String> = const { std::cell::RefCell::new(String::new()) }; }

fn main() -> std::process::ExitCode {
    outer_func();
    std::process::ExitCode::from(0 as u8)
}

#[allow(dead_code)]
fn outer_func() {
    let __sh_loc_outer_var: std::cell::RefCell<Option<String>> = std::cell::RefCell::new(None);
    shv!(__SHV_outer_var, |v| *v.borrow_mut() = "outer".to_string());
    
    inner_func();
    if let Some(__sh_loc) = __sh_loc_outer_var.take() { shv!(__SHV_outer_var, |v| *v.borrow_mut() = __sh_loc); }
}

#[allow(dead_code)]
fn inner_func() {
    let inner_var = "inner".to_string();
    println!("Outer: {}, Inner: {}", shv!(__SHV_outer_var, |v| v.borrow().clone()), inner_var);
    let result = shv!(__SHV_outer_var, |v| v.borrow().trim().parse::<i64>().unwrap_or(0)) + inner_var.trim().parse::<i64>().unwrap_or(0);
    println!("Result: {}", result);
    
}
