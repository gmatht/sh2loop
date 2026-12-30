fn main() -> std::process::ExitCode {
    print!("Hello, World!\n");
    print!("Single quoted\n");
    print!("String with \"escaped\" quotes\n");
    print!("String with 'single' quotes\n");
    println!("exit: {}", (0));
    std::process::ExitCode::SUCCESS
}
