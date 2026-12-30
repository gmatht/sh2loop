use std::sync::atomic::{AtomicBool, Ordering};

static __SH_ARITH_ERR: AtomicBool = AtomicBool::new(false);

fn __sh_pow(a: i64, b: i64) -> i64 {
    if b < 0 { eprintln!("sh2: {} ** {}: exponent less than 0", a, b); std::process::exit(1); }
    a.wrapping_pow(b.clamp(0, u32::MAX as i64) as u32)
}

fn __sh_div(a: i64, b: i64) -> i64 {
    if b == 0 { __SH_ARITH_ERR.store(true, Ordering::Relaxed); 0 } else { a / b }
}

fn __sh_mod(a: i64, b: i64) -> i64 {
    if b == 0 { __SH_ARITH_ERR.store(true, Ordering::Relaxed); 0 } else { a % b }
}

fn __sh_arith_str_norc(v: String) -> String {
    if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { String::new() } else { v }
}

fn main() -> std::process::ExitCode {
    let a: i64;
    let b: i64;
    let c: i64;
    let d: i64;
    let e: i64;
    let f: i64;
    let g: i64;
    let h: i64;
    let i: i64;
    let j: i64;
    let k: i64;
    let l: i64;
    let m: i64;
    let n: i64;
    a = 10;
    b = 3;
    c = 8;
    d = 2;
    e = 7;
    f = 2;
    g = 2;
    h = 3;
    i = 4;
    j = 1;
    k = 6;
    l = 3;
    m = 5;
    n = 2;
    let result = __sh_arith_str_norc(((((__sh_div((a + b) * (c - d),__sh_mod(e,f)) + __sh_pow(g,h)) - (i << j)) | ((k & l) ^ (m | n)))).to_string());
    println!("Deeply nested arithmetic result: {}", result);
    std::process::ExitCode::SUCCESS
}
