fn main() -> std::process::ExitCode {
    let name: String;
    name = std::env::var("USER").unwrap_or_default().chars().map(|__sh_ch| match "ABCDEFGHIJKLMNOPQRSTUVWXYZ".chars().position(|__sh_from_ch| __sh_from_ch == __sh_ch) { Some(i) => "abcdefghijklmnopqrstuvwxyz".chars().nth(i.min(25)).unwrap_or(__sh_ch), None => __sh_ch }).collect::<String>();
    println!("{}", name);
    std::process::ExitCode::SUCCESS
}
