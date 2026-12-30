fn __sh_cutat_last(s: &str, d: &str, head: bool) -> String {
    match s.rfind(d) { Some(i) => if head { s[..i].to_string() } else { s[i + d.len()..].to_string() }, None => s.to_string() }
}

fn main() -> std::process::ExitCode {
    let filename = "my_file.txt".to_string();
    let basename = __sh_cutat_last(&(filename.clone()), ".", true);
    let extension = __sh_cutat_last(&(filename.clone()), ".", false);
    let uppercase = filename.clone().to_uppercase();
    let lowercase = filename.clone().to_lowercase();
    println!("Basename: {}", basename);
    println!("Extension: {}", extension);
    println!("Uppercase: {}", uppercase);
    println!("Lowercase: {}", lowercase);
    std::process::ExitCode::SUCCESS
}
