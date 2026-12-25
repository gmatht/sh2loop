fn main() -> std::process::ExitCode {
    let mut __n: i64;
    let mut i = 1;
    __n = 0;
    let mut __sh_while_ran0 = false;
    let mut __sh_while_last1 = 0;
    while __n < 1000 {
        __sh_while_ran0 = true;
        i = i + 1;
        __n = __n + 1;
        __sh_while_last1 = (0);
    }
    if !__sh_while_ran0 {  } else {  }
    println!("count={}", i);
    std::process::ExitCode::SUCCESS
}
