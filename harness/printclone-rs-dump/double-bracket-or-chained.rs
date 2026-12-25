

fn main() -> std::process::ExitCode {
    if std::path::Path::new("/efi/Default").is_dir() || std::path::Path::new("/boot/Default").is_dir() {
        print!("found\n");
    } else {
        
    }
    println!("exit: {}", 0);
    std::process::ExitCode::SUCCESS
}
