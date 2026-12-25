fn main() -> std::process::ExitCode {
    print!("hello world\n");
    println!("exit: {}", ('s:{let mut c=std::process::Command::new(&["EOF"][0]);c.args(&["EOF"][1..]);let Ok(mut ch)=c.spawn()else{break 's 1};ch.wait().map_or(1,|s|s.code().unwrap_or(1))}));
    std::process::ExitCode::SUCCESS
}
