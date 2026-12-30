use std::sync::atomic::{AtomicBool, Ordering};


static __SH_ARITH_ERR: AtomicBool = AtomicBool::new(false);

fn main() -> std::process::ExitCode {
    complex_func("3".to_string(), "7".to_string());
    complex_func("10".to_string(), "20".to_string());
    std::process::ExitCode::from(0 as u8)
}

#[allow(dead_code)]
fn complex_func(p0: String, p1: String) {
    let x = p0.clone();
    let y = p1.clone();
    let result = { let __sh_value = ((x.trim().parse::<i64>().unwrap_or(0) + y.trim().parse::<i64>().unwrap_or(0))).to_string(); if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { String::new() } else { __sh_value } };
    println!("Sum: {}", result);
    println!("Args: {} {}", x, y);
    
}
