fn main() -> std::process::ExitCode {
    print!("chmod 600 myfile\n");
    println!("exit: {}", (0));
    std::process::ExitCode::SUCCESS
}
