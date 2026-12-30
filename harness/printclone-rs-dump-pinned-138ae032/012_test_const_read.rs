fn main() -> std::process::ExitCode {
    let mut i = 0;
    let mut __sh_while_ran0 = false;
    let mut __sh_while_last1 = 0;
    while i < 10 {
        __sh_while_ran0 = true;
        print!("{}", i);
        i = i + 1;
        __sh_while_last1 = (0);
    }
    if !__sh_while_ran0 {  } else {  }
    println!();
    std::process::ExitCode::SUCCESS
}
