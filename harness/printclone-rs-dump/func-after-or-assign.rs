use std::sync::Mutex;

static __SH_RET: Mutex<String> = Mutex::new(String::new());

thread_local! { #[allow(non_upper_case_globals)] static __SHV_VAR: std::cell::RefCell<String> = const { std::cell::RefCell::new(String::new()) }; }

fn __sh_ret_rc(v: &str) -> i32 {
    match v.trim().parse::<i64>() { Ok(n) => (n & 0xff) as i32, Err(_) => 255 }
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    { let __sh_buf = shv!(__SHV_VAR, |v| v.borrow().clone()) != "";  if !__sh_buf {
        { let __sh_value = "default".to_string(); shv!(__SHV_VAR, |v| *v.borrow_mut() = "default".to_string()); __sh_value };
    }
    }
    println!("{}", my_func());
    std::process::ExitCode::SUCCESS
}

#[allow(dead_code)]
fn my_func() -> String {
    let __sh_value = format!("hello {}", shv!(__SHV_VAR, |v| v.borrow().clone())); *__SH_RET.lock().unwrap() = __sh_value.clone(); let _ = __sh_ret_rc(&__sh_value);
    return __sh_value;
}
