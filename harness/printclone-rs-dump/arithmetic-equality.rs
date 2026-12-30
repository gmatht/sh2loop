thread_local! { #[allow(non_upper_case_globals)] static __SHV_n: std::cell::RefCell<String> = const { std::cell::RefCell::new(String::new()) }; }

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    shv!(__SHV_n, |v| *v.borrow_mut() = "5".to_string());
    if shv!(__SHV_n, |v| v.borrow().trim().parse::<i64>().unwrap_or(0)) == 5 {
        print!("equal\n");
    } else {
    }
    print!("n=[{}]\n", shv!(__SHV_n, |v| v.borrow().clone()));
    std::process::ExitCode::SUCCESS
}
