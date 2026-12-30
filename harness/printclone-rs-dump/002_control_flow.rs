use std::sync::Mutex;
use std::cell::Cell;

static __SH_RET: Mutex<String> = Mutex::new(String::new());

thread_local! { #[allow(non_upper_case_globals)] static __SHV_i: Cell<i64> = const { Cell::new(0) }; }

fn __sh_ret_rc(v: &str) -> i32 {
    match v.trim().parse::<i64>() { Ok(n) => (n & 0xff) as i32, Err(_) => 255 }
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    if std::path::Path::new("file.txt").is_file() {
        print!("File exists\n");
    } else {
        print!("File does not exist\n");
    }
    for __sh_lv1 in [1, 2, 3, 4, 5] {
        shv!(__SHV_i, |v| v.set(__sh_lv1));
        println!("Number: {}", __sh_lv1);
    }
    while shv!(__SHV_i, |v| v.get()) < 10 {
        println!("Counter: {}", shv!(__SHV_i, |v| v.get()));
        shv!(__SHV_i, |v| v.set(shv!(__SHV_i, |v| v.get()) + 1));
    }
    println!("{}", greet("World".to_string()));
    std::process::ExitCode::SUCCESS
}

#[allow(dead_code)]
fn greet(p0: String) -> String {
    let __sh_value = format!("Hello, {}!", p0); *__SH_RET.lock().unwrap() = __sh_value.clone(); let _ = __sh_ret_rc(&__sh_value);
    return __sh_value;
}
