

fn main() -> std::process::ExitCode {
    upper("hello".to_string());
    upper("world".to_string());
    std::process::ExitCode::from(0 as u8)
}

#[allow(dead_code)]
fn upper(p0: String) {
    let val: String;
    val = p0.clone().chars().map(|__sh_ch| match "abcdefghijklmnopqrstuvwxyz".chars().position(|__sh_from_ch| __sh_from_ch == __sh_ch) { Some(i) => "ABCDEFGHIJKLMNOPQRSTUVWXYZ".chars().nth(i.min(25)).unwrap_or(__sh_ch), None => __sh_ch }).collect::<String>();
    println!("{}", val);
    
}
