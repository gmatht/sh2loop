thread_local! { #[allow(non_upper_case_globals)] static __SHV_result: std::cell::RefCell<String> = const { std::cell::RefCell::new(String::new()) }; }

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    shv!(__SHV_result, |v| *v.borrow_mut() = format!("{}", (std::env::var("var").unwrap_or_default().trim().parse::<i64>().unwrap_or(0) + 0).to_string()));
    println!("Eval result: {}", shv!(__SHV_result, |v| v.borrow().clone()));
    std::process::ExitCode::SUCCESS
}
