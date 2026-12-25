

fn main() -> std::process::ExitCode {
    if 0.to_string() == "0" {
        println!("{}", (1i64 + 2i64));
    } else {
        print!("other\n");
    }
    std::process::ExitCode::SUCCESS
}
