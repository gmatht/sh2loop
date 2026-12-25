fn main() -> std::process::ExitCode {
    if std::env::var("x").unwrap_or_default() == "a" {
    } else {
    }
    print!("parsed OK\n");
    std::process::ExitCode::SUCCESS
}
