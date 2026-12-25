use std::cell::Cell;


fn __sh_capture_rc(cmd: &str) -> (String, i32) {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]).stdout(std::process::Stdio::piped());
    c.spawn().map_or((String::new(), 1), |mut ch| ch.wait_with_output().map_or((String::new(), 1), |o| (String::from_utf8_lossy(&o.stdout).trim_end_matches('\n').to_string(), o.status.code().unwrap_or(1))))
}

fn main() -> std::process::ExitCode {
    let __SH_RC: Cell<i32> = Cell::new(0);
    #[allow(non_snake_case)] let LIBSSL = { let (__sh_ch, __sh_res) = __sh_capture_rc(&format!("{} 2>&{}", "'dpkg-query' '-f' '${db:Status-Abbrev}' '-W' 'libssl1.0.?'", "1")); __SH_RC.set(__sh_res); __sh_ch };
    if __SH_RC.get().to_string().trim().parse::<i64>().unwrap_or(0) == 2 {
        print!("LIBSSL=[{}]\n", LIBSSL);
        print!("error\n");
    } else {
        __SH_RC.set(0);
    }
    std::process::ExitCode::from(__SH_RC.get() as u8)
}
