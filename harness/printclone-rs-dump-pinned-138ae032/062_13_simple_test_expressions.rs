

fn main() -> std::process::ExitCode {
    print!("Testing simple test expressions...\n");
    if std::path::Path::new("file.txt").is_file() {
        print!("File exists\n");
    } else {
        print!("File does not exist\n");
        
    }
    println!("done: {}", 0);
    std::process::ExitCode::SUCCESS
}
