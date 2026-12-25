use std::cell::Cell;


fn __sh_spawn(cmd: &str) -> i32 {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]);
    let _ = std::io::Write::flush(&mut std::io::stdout()); (c).spawn().map_or(1, |mut ch| ch.wait().map_or(1, |s| s.code().unwrap_or(1)))
}

fn main() -> std::process::ExitCode {
    let __SH_RC: Cell<i32> = Cell::new(0);
    for var in ["BASH_ENV", "ENV", "MAIL"] {
        { let __sh_buf = {
__SH_RC.set(__sh_spawn(&format!("test \\{}", { let __sh_value = std::env::var("$var").unwrap_or_default(); if __sh_value.is_empty() { String::new() } else { "y".to_string() } })));
__SH_RC.get() == 0
} && {
(0) == 0
}; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if !__sh_buf {
            __SH_RC.set(0);
        }
        }
    }
    print!("parsed OK\n");
    std::process::ExitCode::SUCCESS
}
