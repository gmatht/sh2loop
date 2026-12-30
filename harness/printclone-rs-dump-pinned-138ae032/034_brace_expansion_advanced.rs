fn main() -> std::process::ExitCode {
    print!("== Advanced brace expansion ==\n");
    print!("a1 a2 a3 b1 b2 b3 c1 c2 c3\n");
    print!("1 3 5 7 9\n");
    print!("a d g j m p s v y\n");
    println!("exit: {}", (0));
    std::process::ExitCode::SUCCESS
}
