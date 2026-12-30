fn main() -> std::process::ExitCode {
    let mut i = 0;
    let mut __sh_while_ran0 = false;
    let mut __sh_while_last1 = 0;
    while i < 3 {
        __sh_while_ran0 = true;
        println!("i={}", i);
        i = i + 1;
        __sh_while_last1 = (0);
    }
    std::process::ExitCode::from((if !__sh_while_ran0 { (0) } else { (__sh_while_last1) }) as u8)
}
