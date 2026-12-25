use std::sync::Mutex;

static __SH_BGTHREADS: Mutex<Vec<std::thread::JoinHandle<()>>> = Mutex::new(Vec::new());

fn main() -> std::process::ExitCode {
    let __sh_bgthread = std::thread::spawn(move || {
    std::thread::sleep(std::time::Duration::from_secs_f64(("1").trim().parse::<f64>().unwrap_or(0.0).max(0.0)));
    print!("a\n");
});
__SH_BGTHREADS.lock().unwrap().push(__sh_bgthread);
    print!("b\n");
    println!("exit: {}", (0));
    std::process::ExitCode::SUCCESS
}
