thread_local! { #[allow(non_upper_case_globals)] static __SHV_array: std::cell::RefCell<Vec<String>> = const { std::cell::RefCell::new(Vec::new()) }; }

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    let index = 0i64;
    println!("{}", { let __sh_value = std::env::var("var").unwrap_or_default(); if __sh_value.is_empty() { format!("{}", { let __sh_value = std::env::var("default").unwrap_or_default(); if __sh_value.is_empty() { format!("{}", { let __sh_value = std::env::var("fallback").unwrap_or_default(); if __sh_value.is_empty() { "computed".to_string() } else { __sh_value.to_string() } }) } else { __sh_value.to_string() } }) } else { __sh_value.to_string() } });
    println!("{}", { let __sh_idx = index; let __sh_num = shv!(__SHV_array, |v| v.borrow().len()) as i64; let __sh_pos = if __sh_idx < 0 { __sh_num + __sh_idx } else { __sh_idx }; if __sh_pos >= 0 && __sh_pos < __sh_num { shv!(__SHV_array, |v| v.borrow()[__sh_pos as usize].clone()) } else { String::new() } });
    println!("{}", std::env::var("!prefix*").unwrap_or_default().chars().skip((0) as usize).take((3) as usize).collect::<String>());
    std::process::ExitCode::SUCCESS
}
