fn main() -> std::process::ExitCode {
    print!("== Basic brace expansion ==\n");
    print!("1 2 3 4 5\n");
    print!("a b c\n");
    print!("00 02 04\n");
    println!("exit: {}", (0));
    std::process::ExitCode::SUCCESS
}
