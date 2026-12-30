fn main() -> std::process::ExitCode {
    print!("hello world\r\n");
    print!("goodbye\r\n");
    println!("exit: {}", (0));
    std::process::ExitCode::SUCCESS
}
