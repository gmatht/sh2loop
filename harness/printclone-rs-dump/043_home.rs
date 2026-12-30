use std::cell::Cell;

fn main() -> std::process::ExitCode {
    let __SH_RC: Cell<i32> = Cell::new(0);
    { let __sh_buf = std::env::var("HOME").unwrap_or_default() == std::env::var("HOME").unwrap_or_default() && {
print!("1\n");
(0) == 0
}; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if !__sh_buf {
        print!("-\n");
    }
    }
    { let __sh_buf = format!("{}{}", std::env::var("HOME").unwrap_or_default(), "/Documents") == std::env::var("HOME").unwrap_or_default() && {
print!("2\n");
(0) == 0
}; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if !__sh_buf {
        print!("-\n");
    }
    }
    { let __sh_buf = format!("{}{}", std::env::var("HOME").unwrap_or_default(), "/Documents") == format!("{}/Documents", std::env::var("HOME").unwrap_or_default()) && {
print!("3\n");
(0) == 0
}; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if !__sh_buf {
        print!("-\n");
        __SH_RC.set(0);
    }
    }
    std::process::ExitCode::from(__SH_RC.get() as u8)
}
