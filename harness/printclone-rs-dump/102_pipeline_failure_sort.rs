fn __sh_lines_of(s: &str) -> Vec<String> {
    if s.is_empty() { return Vec::new(); }
    let mut v: Vec<String> = s.split('\n').map(str::to_string).collect();
    if s.ends_with('\n') { v.pop(); }
    v
}

fn main() -> std::process::ExitCode {
    print!("Sort test:\n");
    println!("{}", { let mut __sh_lines: Vec<String> = __sh_lines_of(&("c\nb\na".to_string())); __sh_lines.sort();  __sh_lines.join("\n") });
    print!("---\n");
    println!("{}", { let mut __sh_lines: Vec<String> = __sh_lines_of(&("3\n1\n2".to_string())); __sh_lines.sort_by(|__sh_left, __sh_right| { let (__sh_state, __sh_put) = (__sh_left.trim().parse::<f64>().unwrap_or(0.0), __sh_right.trim().parse::<f64>().unwrap_or(0.0)); __sh_state.partial_cmp(&__sh_put).unwrap_or(std::cmp::Ordering::Equal) });  __sh_lines.join("\n") });
    print!("done\n");
    std::process::ExitCode::SUCCESS
}
