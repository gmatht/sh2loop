fn main() -> std::process::ExitCode {
    let result: String;
    result = "test".to_string().chars().map(|__sh_ch| match "abcdefghijklmnopqrstuvwxyz".chars().position(|__sh_from_ch| __sh_from_ch == __sh_ch) { Some(i) => "ABCDEFGHIJKLMNOPQRSTUVWXYZ".chars().nth(i.min(25)).unwrap_or(__sh_ch), None => __sh_ch }).collect::<String>();
    println!("{}", result);
    std::process::ExitCode::SUCCESS
}
