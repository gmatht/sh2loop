use std::sync::Mutex;

static __SH_RET: Mutex<String> = Mutex::new(String::new());

fn main() -> std::process::ExitCode {
    println!("{}", exitScript());
    println!("exit: {}", (0));
    std::process::ExitCode::SUCCESS
}

#[allow(non_snake_case, dead_code)]
fn exitScript() -> String {
    let __sh_value = "called exitScript".to_string(); *__SH_RET.lock().unwrap() = __sh_value.clone(); let _ = (match (&__sh_value).trim().parse::<i64>() { Ok(n) => (n & 0xff) as i32, Err(_) => 255 });
    return __sh_value;
}
