fn __sh_split_words(s: &str) -> Vec<String> {
    s.split(|c: char| c == ' ' || c == '\t' || c == '\n').filter(|w| !w.is_empty()).map(str::to_string).collect()
}

fn main() -> std::process::ExitCode {
    let __sh_argv = || -> Vec<String> { std::env::args().skip(1).collect() };
    { let __sh_w = [__sh_split_words(&0.to_string())].concat(); if !__sh_w.is_empty() { print!("{}", __sh_w.join(" ")); } println!(); }
    println!("{}", __sh_argv().join(" "));
    println!("{}", __sh_argv().join(" "));
    std::process::ExitCode::SUCCESS
}
