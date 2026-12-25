fn main() -> std::process::ExitCode {
    let name = "John Doe";
    println!("Hello {}", "John_Doe");
    println!("Length: {}", (name.len() as i64).to_string());
    println!("First: {}", name.chars().skip((0) as usize).take((4) as usize).collect::<String>());
    println!("Last: {}", { let __sh_rev: Vec<char> = name.chars().collect(); __sh_rev.iter().rev().take(3).rev().collect::<String>() });
    std::process::ExitCode::SUCCESS
}
