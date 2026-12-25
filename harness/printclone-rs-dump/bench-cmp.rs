use std::cell::Cell;

fn main() -> std::process::ExitCode {
    let __SH_RC: Cell<i32> = Cell::new(0);
    { let __sh_buf = "abc" == "abc"; __SH_RC.set(if __sh_buf { 0 } else { 1 }); __sh_buf };
    println!("eq={}", __SH_RC.get());
    { let __sh_buf = "abc" != "xyz"; __SH_RC.set(if __sh_buf { 0 } else { 1 }); __sh_buf };
    println!("ne={}", __SH_RC.get());
    { let __sh_buf = 5 < 10; __SH_RC.set(if __sh_buf { 0 } else { 1 }); __sh_buf };
    println!("lt={}", __SH_RC.get());
    std::process::ExitCode::SUCCESS
}
