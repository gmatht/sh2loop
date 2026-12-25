fn main() -> std::process::ExitCode {
    print!("Trap set\n");
    println!("exit: {}", (0));
    std::process::ExitCode::SUCCESS
}
