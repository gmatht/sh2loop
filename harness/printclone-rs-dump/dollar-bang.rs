use std::sync::atomic::{AtomicI32, Ordering};

fn main() -> std::process::ExitCode {
    let __SH_BGPID: AtomicI32 = AtomicI32::new(0);
    println!("background: {}", { let __sh_bgpid = __SH_BGPID.load(Ordering::Relaxed); if __sh_bgpid == 0 { String::new() } else { __sh_bgpid.to_string() } });
    std::process::ExitCode::SUCCESS
}
