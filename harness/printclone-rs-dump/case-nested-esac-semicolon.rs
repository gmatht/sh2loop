fn main() -> std::process::ExitCode {
    let __sh_arg = |i: usize| std::env::args().nth(i + 1).unwrap_or_default();
    if __sh_arg(0) == "a" {
        if __sh_arg(1) == "x" {
            print!("x\n");
        } else {
        }
    } else if __sh_arg(0) == "b" {
        print!("b\n");
    } else {
    }
    std::process::ExitCode::SUCCESS
}
