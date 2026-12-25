fn main() -> std::process::ExitCode {
    let __sh_argv = || -> Vec<String> { std::env::args().skip(1).collect() };
    #[allow(non_snake_case)] let OPTS = { let __sh_value = __sh_argv().join(" "); if __sh_value.is_empty() { "default".to_string() } else { __sh_value.to_string() } };
    println!("{}", OPTS);
    std::process::ExitCode::SUCCESS
}
