fn __sh_cutat(s: &str, d: &str, head: bool) -> String {
    match s.find(d) { Some(i) => if head { s[..i].to_string() } else { s[i + d.len()..].to_string() }, None => s.to_string() }
}

fn __sh_cutat_last(s: &str, d: &str, head: bool) -> String {
    match s.rfind(d) { Some(i) => if head { s[..i].to_string() } else { s[i + d.len()..].to_string() }, None => s.to_string() }
}

fn main() -> std::process::ExitCode {
    print!("Testing complex parameter expansions...\n");
    let complex_var = "hello world".to_string();
    println!("{}", __sh_cutat(&(complex_var.clone()), "o", false));
    println!("{}", __sh_cutat_last(&(complex_var.clone()), "o", false));
    println!("{}", __sh_cutat_last(&(complex_var.clone()), "o", true));
    println!("{}", __sh_cutat(&(complex_var.clone()), "o", true));
    std::process::ExitCode::SUCCESS
}
