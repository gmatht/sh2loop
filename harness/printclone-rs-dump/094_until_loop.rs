fn main() -> std::process::ExitCode {
    let mut count = 3;
    let mut __sh_while_ran0 = false;
    let mut __sh_while_last1 = 0;
    while count != 0 {
        __sh_while_ran0 = true;
        println!("count={}", count);
        count = count - 1;
        __sh_while_last1 = (0);
    }
    std::process::ExitCode::from((if !__sh_while_ran0 { (0) } else { (__sh_while_last1) }) as u8)
}
