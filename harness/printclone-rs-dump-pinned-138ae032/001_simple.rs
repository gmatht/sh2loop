fn __sh_split_words(s: &str) -> Vec<String> {
    s.split(|c: char| c == ' ' || c == '\t' || c == '\n').filter(|w| !w.is_empty()).map(str::to_string).collect()
}

fn main() -> std::process::ExitCode {
    print!("Hello, World!\n");
    if std::path::Path::new("test.txt").is_file() {
        print!("File exists\n");
    }
    for i in [1, 2, 3, 4, 5] {
        { let __sh_w = [__sh_split_words(&i.to_string())].concat(); if !__sh_w.is_empty() { print!("{}", __sh_w.join(" ")); } println!(); }
    }
    std::process::ExitCode::SUCCESS
}
