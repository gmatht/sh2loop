#![allow(non_upper_case_globals)]
use std::cell::Cell;

thread_local! {
static __SHV_x: Cell<i64> = const { Cell::new(0) };
}

fn __sh_spawn(cmd: &str) -> i32 {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]);
    let _ = std::io::Write::flush(&mut std::io::stdout()); (c).spawn().map_or(1, |mut ch| ch.wait().map_or(1, |s| s.code().unwrap_or(1)))
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    shv!(__SHV_x, |v| v.set(42));
    std::process::ExitCode::from((__sh_spawn(&format!("echo \"The answer is {}\"", shv!(__SHV_x, |v| v.get()).to_string()))) as u8)
}
