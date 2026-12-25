fn main() -> std::process::ExitCode {
    if (0).to_string().trim().parse::<i64>().unwrap_or(0) == 0 {
        print!("ok\n");
    } else {
    }
    std::process::ExitCode::SUCCESS
}
