use std::sync::Mutex;

static __SH_BG: Mutex<Vec<(u32, std::process::Child)>> = Mutex::new(Vec::new());
static __SH_BGTHREADS: Mutex<Vec<std::thread::JoinHandle<()>>> = Mutex::new(Vec::new());

fn main() -> std::process::ExitCode {
    let __sh_bgthread = std::thread::spawn(move || {
    std::thread::sleep(std::time::Duration::from_secs_f64(("1").trim().parse::<f64>().unwrap_or(0.0).max(0.0)));
    print!("Starting\n");
});
__SH_BGTHREADS.lock().unwrap().push(__sh_bgthread);
    let __sh_bgthread = std::thread::spawn(move || {
    std::thread::sleep(std::time::Duration::from_secs_f64(("2").trim().parse::<f64>().unwrap_or(0.0).max(0.0)));
    print!("Processing\n");
});
__SH_BGTHREADS.lock().unwrap().push(__sh_bgthread);
    { for (_, mut h) in std::mem::take(&mut *__SH_BG.lock().unwrap()) { let _ = h.wait(); }
    for th in std::mem::take(&mut *__SH_BGTHREADS.lock().unwrap()) { let _ = th.join(); } }
    print!("All done\n");
    println!("exit: {}", (0));
    std::process::ExitCode::SUCCESS
}
