use std::sync::atomic::{AtomicBool, Ordering};

use std::cell::Cell;
thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
}

static __SH_ARITH_ERR: AtomicBool = AtomicBool::new(false);

fn __sh_div(a: i64, b: i64) -> i64 {
    if b == 0 { __SH_ARITH_ERR.store(true, Ordering::Relaxed); 0 } else { a / b }
}

fn __sh_mod(a: i64, b: i64) -> i64 {
    if b == 0 { __SH_ARITH_ERR.store(true, Ordering::Relaxed); 0 } else { a % b }
}

fn __sh_num_of(s: &str) -> i64 {
    s.trim().parse::<i64>().unwrap_or(0)
}

fn main() -> std::process::ExitCode {
    print!("=== Number Factorization Examples ===\n");
    factorize("12");
    factorize("28");
    factorize("100");
    factorize("12345");
    print!("Factorization complete!\n");
    std::process::ExitCode::SUCCESS
}

#[allow(dead_code)]
fn factorize(p0: &str) {
    let mut n = format!("{}", p0);
    let mut divisor = 2;
    let mut factors = "".to_string();
    print!("Factors of {}: ", n);
    __SH_RC.set(0);
    let mut __sh_while_ran4 = false;
    let mut __sh_while_last5 = 0;
    while __sh_num_of(&n) > 1 {
        __sh_while_ran4 = true;
        let mut __sh_while_ran6 = false;
        let mut __sh_while_last7 = 0;
        while __sh_mod(__sh_num_of(&n),divisor) == 0 {
            __sh_while_ran6 = true;
            factors = if factors.clone() == "" { divisor.to_string() } else { format!("{} * {}", factors, divisor) };
            n = { let __sh_value = (__sh_div(__sh_num_of(&n),divisor)).to_string(); let __sh_failed = __SH_ARITH_ERR.swap(false, Ordering::Relaxed); let _ = if __sh_failed { 1 } else { 0 }; if __sh_failed { String::new() } else { __sh_value } };
            __sh_while_last7 = (0);
        }
        if !__sh_while_ran6 { __SH_RC.set(0); } else { __SH_RC.set(__sh_while_last7); }
        divisor = divisor + 1;
        __SH_RC.set(0);
        if (divisor * divisor) > __sh_num_of(&n) {
            if __sh_num_of(&n) > 1 {
                factors = if factors.clone() == "" { n.clone() } else { format!("{} * {}", factors, n) };
                __SH_RC.set(0);
            } else {
                __SH_RC.set(0);
            }
            __sh_while_last5 = (0);
            break;
        } else {
            __SH_RC.set(0);
        }
        __sh_while_last5 = __SH_RC.get();
    }
    if !__sh_while_ran4 { __SH_RC.set(0); } else { __SH_RC.set(__sh_while_last5); }
    println!("{}", factors);
    __SH_RC.set(0);
}
