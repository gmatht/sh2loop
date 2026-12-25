use std::sync::atomic::{AtomicBool, Ordering};

static __SH_ARITH_ERR: AtomicBool = AtomicBool::new(false);

fn __sh_arith_str_norc(v: String) -> String {
    if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { String::new() } else { v }
}

fn main() -> std::process::ExitCode {
    let mut i = __sh_arith_str_norc((2).to_string());
    println!("i={}", i);
    let __sh_arith_value0 = ({ let __sh_out = i.trim().parse::<i64>().unwrap_or(0); i = (i.trim().parse::<i64>().unwrap_or(0) +1).to_string(); __sh_out } + { i = (i.trim().parse::<i64>().unwrap_or(0) +1).to_string(); i.trim().parse::<i64>().unwrap_or(0) }).to_string();
    let j = __sh_arith_value0.clone();
    { let __sh_value = __sh_arith_value0; let __sh_num = __sh_value.trim().parse::<i64>().unwrap_or(0); let _ = if __sh_num != 0 { 0 } else { 1 }; __sh_value };
    println!("j={}", j);
    std::process::ExitCode::SUCCESS
}
