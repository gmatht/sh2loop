fn __sh_cutat(s: &str, d: &str, head: bool) -> String {
    match s.find(d) { Some(i) => if head { s[..i].to_string() } else { s[i + d.len()..].to_string() }, None => s.to_string() }
}

fn __sh_cutat_last(s: &str, d: &str, head: bool) -> String {
    match s.rfind(d) { Some(i) => if head { s[..i].to_string() } else { s[i + d.len()..].to_string() }, None => s.to_string() }
}

fn main() -> std::process::ExitCode {
    let s = "abc:def:ghi".to_string();
    println!("short-prefix={}", __sh_cutat(&(s.clone()), ":", false));
    println!("long-prefix={}", __sh_cutat_last(&(s.clone()), ":", false));
    println!("short-suffix={}", __sh_cutat_last(&(s.clone()), ":", true));
    println!("long-suffix={}", __sh_cutat(&(s.clone()), ":", true));
    std::process::ExitCode::SUCCESS
}
