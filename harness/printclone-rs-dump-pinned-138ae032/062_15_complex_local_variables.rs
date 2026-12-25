

fn main() -> std::process::ExitCode {
    test_locals("hello".to_string(), "world".to_string());
    std::process::ExitCode::from(0 as u8)
}

#[allow(dead_code)]
fn test_locals(p0: String, p1: String) {
    let var1 = p0.clone();
    let var2 = { let __sh_value = p1.clone(); if __sh_value.is_empty() { "default_value".to_string() } else { __sh_value.to_string() } };
    let var3 = var1.clone().chars().map(|__sh_ch| match "abcdefghijklmnopqrstuvwxyz".chars().position(|__sh_from_ch| __sh_from_ch == __sh_ch) { Some(i) => "ABCDEFGHIJKLMNOPQRSTUVWXYZ".chars().nth(i.min(25)).unwrap_or(__sh_ch), None => __sh_ch }).collect::<String>();
    println!("Var1: {}", var1);
    println!("Var2: {}", var2);
    println!("Var3: {}", var3);
    
}
