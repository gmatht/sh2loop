

fn main() -> std::process::ExitCode {
    if std::path::Path::new("/tmp").is_dir() || std::path::Path::new("/var").is_dir() {
        print!("ok\n");
    } else {
        
    }
    println!("exit: {}", 0);
    std::process::ExitCode::SUCCESS
}
