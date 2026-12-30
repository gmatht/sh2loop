use std::cell::Cell;

fn main() -> std::process::ExitCode {
    let __SH_RC: Cell<i32> = Cell::new(0);
    for i in [1, 2, 3] {
        { let __sh_buf = i == 2; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if __sh_buf {
            println!("hit={}", i);
            __SH_RC.set(0);
        }
        }
    }
    { let __sh_buf = __SH_RC.get().to_string() == "0"; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if __sh_buf {
        print!("status-zero\n");
    }
    }
    { let __sh_buf = (0).to_string() == "0"; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if __sh_buf {
        print!("status-zero2\n");
        __SH_RC.set(0);
    }
    }
    std::process::ExitCode::from(__SH_RC.get() as u8)
}
