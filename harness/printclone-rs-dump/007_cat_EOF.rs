fn main() -> std::process::ExitCode {
    print!(r#"alpha
beta
gamma ...
"#);
    print!(r#"oyster
snapper
salmon
"#);
    print!("Fin. That is all folks.\n");
    println!("exit: {}", (0));
    std::process::ExitCode::SUCCESS
}
