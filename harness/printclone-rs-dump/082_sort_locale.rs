fn __sh_lines_of(s: &str) -> Vec<String> {
    if s.is_empty() { return Vec::new(); }
    let mut v: Vec<String> = s.split('\n').map(str::to_string).collect();
    if s.ends_with('\n') { v.pop(); }
    v
}

fn main() -> std::process::ExitCode {
    println!("{}", { let mut __sh_lines: Vec<String> = __sh_lines_of(&("c\na\nb".to_string())); __sh_lines.sort();  __sh_lines.join("\n") });
    println!("exit: {}", ((0) as i32));
    std::process::ExitCode::SUCCESS
}
