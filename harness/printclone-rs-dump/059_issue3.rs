fn main() -> std::process::ExitCode {
    let __sh_argv = || -> Vec<String> { std::env::args().skip(1).collect() };
    if __sh_argv().len().to_string().trim().parse::<i64>().unwrap_or(0) < 2 {
        print!("One\n");
        print!("Two\n");
    } else {
    }
    std::process::ExitCode::SUCCESS
}
