fn main() -> std::process::ExitCode {
    let __sh_arg = |i: usize| std::env::args().nth(i + 1).unwrap_or_default();
    println!("Invalid configuration `{}\\': more than four components", __sh_arg(0));
    {}
    std::process::exit(1);
}
