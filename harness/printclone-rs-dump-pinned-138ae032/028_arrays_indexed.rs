thread_local! { #[allow(non_upper_case_globals)] static __SHV_x: std::cell::RefCell<String> = const { std::cell::RefCell::new(String::new()) }; }

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    print!("== Indexed arrays ==\n");
    let arr = ["one".to_string(), "two".to_string(), "three".to_string()];
    println!("{}", arr[1].clone());
    println!("{}", 3i64);
    let __sh_items0 = arr.to_vec();
    let mut __sh_index1: usize = 0;
    loop {
    if !(__sh_index1 < __sh_items0.len()) { break; }
        shv!(__SHV_x, |v| *v.borrow_mut() = __sh_items0[__sh_index1].clone());
        print!("{} ", shv!(__SHV_x, |v| v.borrow().clone()));
    __sh_index1 += 1;
    }
    println!();
    std::process::ExitCode::SUCCESS
}
