fn main() -> std::process::ExitCode {
    let mut i: i64;
    let mut s = 0;
    i = 0;
    let mut __sh_while_ran0 = false;
    let mut __sh_while_last1 = 0;
    while i < 100 {
        __sh_while_ran0 = true;
        s = s + i;
        i = i + 1;
        __sh_while_last1 = (0);
    }
    if !__sh_while_ran0 {  } else {  }
    println!("sum={}", s);
    std::process::ExitCode::SUCCESS
}
