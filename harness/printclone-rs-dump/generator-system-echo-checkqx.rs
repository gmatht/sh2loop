
use std::cell::Cell;
thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
}

fn __sh_spawn_argv(argv: &[&str]) -> i32 {
    if argv.is_empty() { return 0; }
    let mut c = std::process::Command::new(argv[0]);
    c.args(&argv[1..]);
    let _ = std::io::Write::flush(&mut std::io::stdout()); (c).spawn().map_or(1, |mut ch| ch.wait().map_or(1, |s| s.code().unwrap_or(1)))
}

fn main() -> std::process::ExitCode {
    { let __sh_operand: Vec<String> = vec!["test".to_string()]; INFO(&__sh_operand); }
    std::process::ExitCode::from(__SH_RC.get() as u8)
}

#[allow(non_snake_case, dead_code)]
fn INFO(__argv: &[String]) {
    __SH_RC.set(__sh_spawn_argv(&["/bin/echo", "-e", &*(format!("hello {}", __argv.to_vec().join(" ")))]));
}
