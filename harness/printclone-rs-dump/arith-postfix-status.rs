use std::sync::atomic::{AtomicBool, Ordering};

fn main() -> std::process::ExitCode {
    let __SH_ARITH_ERR: AtomicBool = AtomicBool::new(false);
    let mut i = 0;
    let __sh_arith_value0 = { let __sh_out = i; i = i +1; __sh_out };
    let __sh_num1 = if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { 0 } else { __sh_arith_value0 };
    println!("post0={}", (if __sh_num1 != 0 { 0 } else { 1 }));
    let __sh_arith_value2 = { i = i +1; i };
    let __sh_num3 = if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { 0 } else { __sh_arith_value2 };
    println!("pre={}", (if __sh_num3 != 0 { 0 } else { 1 }));
    i = 5;
    let __sh_arith_value4 = { let __sh_out = i; let _ = i +1; __sh_out };
    let __sh_num5 = if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { 0 } else { __sh_arith_value4 };
    println!("post5={}", (if __sh_num5 != 0 { 0 } else { 1 }));
    std::process::ExitCode::SUCCESS
}
