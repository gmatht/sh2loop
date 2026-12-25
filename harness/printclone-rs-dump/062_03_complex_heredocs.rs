fn main() -> std::process::ExitCode {
    print!("Testing complex here-documents...\n");
    print!(r#"This is a test line
This is not a test line
This is another test line
"#);
    println!("done: {}", (0));
    std::process::ExitCode::SUCCESS
}
