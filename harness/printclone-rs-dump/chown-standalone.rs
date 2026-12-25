fn main() -> std::process::ExitCode {
    print!("chown root:root /tmp/testfile\n");
    println!("exit: {}", (0));
    std::process::ExitCode::SUCCESS
}
