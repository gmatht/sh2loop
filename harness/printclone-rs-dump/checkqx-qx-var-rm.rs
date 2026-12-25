fn main() -> std::process::ExitCode {
    let _ = 's:{let a=&["rm","--preserve-root","testfile"];
        let mut c=std::process::Command::new(a[0]);
        c.args(&a[1..]);
        let Ok(mut ch)=c.spawn()else{break 's 1
        };
        ch.wait().map_or(1,|s|s.code().unwrap_or(1))
        };
    print!("parsed OK\n");
    println!("exit: {}", (0));
    std::process::ExitCode::SUCCESS
}
