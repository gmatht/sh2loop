

fn main() -> std::process::ExitCode {
    if std::path::Path::new("file.txt").is_file() {
        print!("File exists\n");
    } else {
        print!("File does not exist\n");
        
    }
    println!("exit: {}", 0);
    std::process::ExitCode::SUCCESS
}
