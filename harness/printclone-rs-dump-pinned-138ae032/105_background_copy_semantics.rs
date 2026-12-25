use std::sync::Mutex;

static __SH_BG: Mutex<Vec<(u32, std::process::Child)>> = Mutex::new(Vec::new());
static __SH_BGTHREADS: Mutex<Vec<std::thread::JoinHandle<()>>> = Mutex::new(Vec::new());

thread_local! { #[allow(non_upper_case_globals)] static __SHV_x: std::cell::RefCell<String> = const { std::cell::RefCell::new(String::new()) }; }

fn __sh_wait_all() {
    let hs = std::mem::take(&mut *__SH_BG.lock().unwrap());
    for (_, mut h) in hs { let _ = h.wait(); }
    let ths = std::mem::take(&mut *__SH_BGTHREADS.lock().unwrap());
    for th in ths { let _ = th.join(); }
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    shv!(__SHV_x, |v| *v.borrow_mut() = "1".to_string());
    let __sh_bgthread = std::thread::spawn(move || {
    shv!(__SHV_x, |v| *v.borrow_mut() = "2".to_string());
});
__SH_BGTHREADS.lock().unwrap().push(__sh_bgthread);
    __sh_wait_all();
    println!("x={}", shv!(__SHV_x, |v| v.borrow().clone()));
    std::process::ExitCode::SUCCESS
}
