fn __sh_lines_of(s: &str) -> Vec<String> {
    if s.is_empty() { return Vec::new(); }
    let mut v: Vec<String> = s.split('\n').map(str::to_string).collect();
    if s.ends_with('\n') { v.pop(); }
    v
}

fn main() -> std::process::ExitCode {
    print!("Multi-stage:\n");
    println!("{}", { let __sh_text: String = { let mut __sh_lines: Vec<String> = __sh_lines_of(&("hello world".to_string().chars().map(|__sh_ch| match " ".chars().position(|__sh_from_ch| __sh_from_ch == __sh_ch) { Some(i) => "\n".chars().nth(i.min(0)).unwrap_or(__sh_ch), None => __sh_ch }).collect::<String>())); __sh_lines.sort();  __sh_lines.join("\n") }; let __sh_num: i64 = 2; let __sh_lines: Vec<&str> = __sh_text.split('\n').collect(); let __sh_count = __sh_lines.len(); if __sh_num <= 0 { String::new() } else { let __sh_stop = (__sh_num as usize).min(__sh_count); __sh_lines[..__sh_stop].join("\n") } });
    print!("done\n");
    std::process::ExitCode::SUCCESS
}
