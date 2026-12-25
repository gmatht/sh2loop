thread_local! { #[allow(non_upper_case_globals)] static __SHV_a: std::cell::RefCell<String> = const { std::cell::RefCell::new(String::new()) }; }

fn __sh_split_words(s: &str) -> Vec<String> {
    s.split(|c: char| c == ' ' || c == '\t' || c == '\n').filter(|w| !w.is_empty()).map(str::to_string).collect()
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    let __sv0_0: String;
    shv!(__SHV_a, |v| *v.borrow_mut() = "1".to_string());
    { let __sh_w = [__sh_split_words(&shv!(__SHV_a, |v| v.borrow().clone()))].concat(); if !__sh_w.is_empty() { print!("{}", __sh_w.join(" ")); } println!(); }
    __sv0_0 = shv!(__SHV_a, |v| v.borrow().clone());
    shv!(__SHV_a, |v| *v.borrow_mut() = "2".to_string());
    { let __sh_w = [__sh_split_words(&shv!(__SHV_a, |v| v.borrow().clone()))].concat(); if !__sh_w.is_empty() { print!("{}", __sh_w.join(" ")); } println!(); }
    shv!(__SHV_a, |v| *v.borrow_mut() = __sv0_0.clone());
    { let __sh_w = [__sh_split_words(&shv!(__SHV_a, |v| v.borrow().clone()))].concat(); if !__sh_w.is_empty() { print!("{}", __sh_w.join(" ")); } println!(); }
    { let __sh_w = [__sh_split_words(&shv!(__SHV_a, |v| v.borrow().clone()))].concat(); if !__sh_w.is_empty() { print!("{}", __sh_w.join(" ")); } println!(); }
    std::process::ExitCode::SUCCESS
}
