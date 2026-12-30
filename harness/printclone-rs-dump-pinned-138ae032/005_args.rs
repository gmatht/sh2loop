thread_local! { #[allow(non_upper_case_globals)] static __SHV_a: std::cell::RefCell<String> = const { std::cell::RefCell::new(String::new()) }; }

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    let __sh_argv = || -> Vec<String> { std::env::args().skip(1).collect() };
    print!("== Argument count ==\n");
    println!("{}", __sh_argv().len() as i64);
    print!("== Arguments ==\n");
    let __sh_items0 = __sh_argv();
    let mut __sh_index1: usize = 0;
    loop {
    if !(__sh_index1 < __sh_items0.len()) { break; }
        shv!(__SHV_a, |v| *v.borrow_mut() = __sh_items0[__sh_index1].clone());
        println!("Arg: {}", shv!(__SHV_a, |v| v.borrow().clone()));
    __sh_index1 += 1;
    }
    std::process::ExitCode::SUCCESS
}
