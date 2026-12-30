fn main() -> std::process::ExitCode {
    let __sh_arg = |i: usize| std::env::args().nth(i + 1).unwrap_or_default();
    print!("Testing simple case patterns...\n");
    if __sh_arg(0) == "test" {
        print!("Matched test\n");
    } else {
        print!("Default case\n");
    }
    std::process::ExitCode::SUCCESS
}
