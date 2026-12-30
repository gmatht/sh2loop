use std::cell::RefCell;

thread_local! {
static __SHV_DEBUG: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_LOG_LEVEL: RefCell<String> = const { RefCell::new(String::new()) };
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    shv!(__SHV_DEBUG, |v| *v.borrow_mut() = "1".to_string());
    std::env::set_var("DEBUG", "1");
    shv!(__SHV_LOG_LEVEL, |v| *v.borrow_mut() = "verbose".to_string());
    std::env::set_var("LOG_LEVEL", "verbose");
    let __sh_sv0 = shv!(__SHV_DEBUG, |v| v.borrow().clone());
    shv!(__SHV_DEBUG, |v| *v.borrow_mut() = String::new());
    println!("Inner: LOG_LEVEL={}, DEBUG={}", shv!(__SHV_LOG_LEVEL, |v| v.borrow().clone()), { let __sh_value = shv!(__SHV_DEBUG, |v| v.borrow().clone()); if __sh_value.is_empty() { "unset".to_string() } else { __sh_value.to_string() } });
    shv!(__SHV_DEBUG, |v| *v.borrow_mut() = __sh_sv0);
    println!("Outer: LOG_LEVEL={}, DEBUG={}", shv!(__SHV_LOG_LEVEL, |v| v.borrow().clone()), shv!(__SHV_DEBUG, |v| v.borrow().clone()));
    std::process::ExitCode::SUCCESS
}
