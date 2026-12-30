
use std::cell::Cell;
thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
}

fn __sh_substr(s: &str, off: i64, len: i64) -> String {
    let n = s.chars().count() as i64;
    let o = (if off < 0 { n + off } else { off }).clamp(0, n);
    let l = if len < 0 { (n + len).saturating_sub(o) } else { len };
    s.chars().skip(o as usize).take(l.clamp(0, n - o) as usize).collect()
}

fn main() -> std::process::ExitCode {
    print_chars("HELLOWORLD".to_string(), "10".to_string());
    std::process::ExitCode::from(__SH_RC.get() as u8)
}

#[allow(dead_code)]
fn print_chars(p0: String, p1: String) {
    let mut ch = String::new();
    let s = p0.clone();
    let mut i = 0;
    let len = p1.clone();
    __SH_RC.set(0);
    let mut __sh_while_ran2 = false;
    let mut __sh_while_last3 = 0;
    while i < len.trim().parse::<i64>().unwrap_or(0) {
        __sh_while_ran2 = true;
        ch = __sh_substr(&(s.clone()), i, 1);
        print!("{}", ch);
        i = i + 1;
        __sh_while_last3 = (0);
    }
    if !__sh_while_ran2 { __SH_RC.set(0); } else { __SH_RC.set(__sh_while_last3); }
    println!();
    __SH_RC.set(0);
}
