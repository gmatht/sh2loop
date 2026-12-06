use std::sync::atomic::{AtomicBool, Ordering};

fn main() -> std::process::ExitCode {
    let __SH_ARITH_ERR: AtomicBool = AtomicBool::new(false);
    let mut i = { let __sh_value = (2).to_string(); let __sh_failed = __SH_ARITH_ERR.swap(false, Ordering::Relaxed); let _ = if __sh_failed { 1 } else { 0 }; if __sh_failed { String::new() } else { __sh_value } };
    println!("i={}", i.clone());
    let __sh_arith_value0 = ({ let __sh_out = i.trim().parse::<i64>().unwrap_or(0); i = (i.trim().parse::<i64>().unwrap_or(0) +1).to_string(); __sh_out } + { i = (i.trim().parse::<i64>().unwrap_or(0) +1).to_string(); i.trim().parse::<i64>().unwrap_or(0) }).to_string();
    let j = __sh_arith_value0.clone();
    { let __sh_value = __sh_arith_value0; let __sh_num = __sh_value.trim().parse::<i64>().unwrap_or(0); let _ = if __sh_num != 0 { 0 } else { 1 }; __sh_value };
    println!("j={}", j.clone());
    std::process::ExitCode::SUCCESS
}
