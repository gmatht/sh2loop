fn __sh_substr(s: &str, off: i64, len: i64) -> String {
    let n = s.chars().count() as i64;
    let o = (if off < 0 { n + off } else { off }).clamp(0, n);
    let l = if len < 0 { (n + len).saturating_sub(o) } else { len };
    s.chars().skip(o as usize).take(l.clamp(0, n - o) as usize).collect()
}

fn main() -> std::process::ExitCode {
    let mut ch = String::new();
    let s = "HELLOWORLD";
    let mut i = 0;
    let len = s.len() as i64;
    let mut __sh_while_ran0 = false;
    let mut __sh_while_last1 = 0;
    while i < len {
        __sh_while_ran0 = true;
        ch = __sh_substr(&(s), i, 1);
        print!("{}", ch);
        i = i + 1;
        __sh_while_last1 = (0);
    }
    if !__sh_while_ran0 {  } else {  }
    println!();
    std::process::ExitCode::SUCCESS
}
