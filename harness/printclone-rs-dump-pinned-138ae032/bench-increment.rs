use std::sync::atomic::{AtomicBool, Ordering};

fn main() -> std::process::ExitCode {
    let __SH_ARITH_ERR: AtomicBool = AtomicBool::new(false);
    let mut __n: i64;
    let mut i = 1;
    __n = 0;
    let mut __sh_while_ran0 = false;
    let mut __sh_while_last1 = 0;
    while __n < 1000 {
        __sh_while_ran0 = true;
        let __sh_arith_value2 = { let __sh_out = i; i = i +1; __sh_out };
        let __sh_num3 = if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { 0 } else { __sh_arith_value2 };
        let _ = if __sh_num3 != 0 { 0 } else { 1 }; 
        __n = __n + 1;
        __sh_while_last1 = (0);
    }
    if !__sh_while_ran0 {  } else {  }
    println!("increment={}", i);
    std::process::ExitCode::SUCCESS
}
