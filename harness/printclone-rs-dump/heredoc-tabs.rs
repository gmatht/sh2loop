use std::sync::Mutex;

fn main() -> std::process::ExitCode {
    { let __sh_c = "hello world\n".to_string(); let _ = std::io::Write::write_all(&mut std::io::stdout(), __sh_c.as_bytes()); }
    println!("exit: {}", (0));
    std::process::ExitCode::SUCCESS
}
