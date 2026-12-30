fn main() -> std::process::ExitCode {
    println!("{}", "hello".to_string().chars().map(|__sh_ch| match "abcdefghijklmnopqrstuvwxyz".chars().position(|__sh_from_ch| __sh_from_ch == __sh_ch) { Some(i) => "ABCDEFGHIJKLMNOPQRSTUVWXYZ".chars().nth(i.min(25)).unwrap_or(__sh_ch), None => __sh_ch }).collect::<String>());
    println!("exit: {}", ((0) as i32));
    std::process::ExitCode::SUCCESS
}
