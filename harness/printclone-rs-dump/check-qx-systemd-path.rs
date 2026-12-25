

fn main() -> std::process::ExitCode {
    if std::path::Path::new("/run/systemd/system").is_dir() {
        print!("systemd\n");
    } else {
        
    }
    println!("exit: {}", 0);
    std::process::ExitCode::SUCCESS
}
