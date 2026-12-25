use std::sync::Mutex;

static __SH_RET: Mutex<String> = Mutex::new(String::new());

fn main() -> std::process::ExitCode {
    println!("{}", greet("World".to_string()));
    std::process::ExitCode::SUCCESS
}

#[allow(dead_code)]
fn greet(p0: String) -> String {
    let __sh_value = format!("Hello, {}!", p0); *__SH_RET.lock().unwrap() = __sh_value.clone(); let _ = (match (&__sh_value).trim().parse::<i64>() { Ok(n) => (n & 0xff) as i32, Err(_) => 255 });
    return __sh_value;
}
