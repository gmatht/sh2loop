fn main() -> std::process::ExitCode {
    println!("exit: {}", ('s:{let a=&["/bin/echo","-e","hello world"];
        let mut c=std::process::Command::new(a[0]);
        c.args(&a[1..]);
        let Ok(mut ch)=c.spawn()else{break 's 1
        };
        ch.wait().map_or(1,|s|s.code().unwrap_or(1))
        }));
    std::process::ExitCode::SUCCESS
}
