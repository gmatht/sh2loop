fn main() -> std::process::ExitCode {
    { let __sh_res = std::env::set_current_dir(".."); let _ = if __sh_res.is_ok() { 0 } else { 1 }; };
    println!("exit: {}", ('s:{let mut c=std::process::Command::new(&["ls"][0]);c.args(&["ls"][1..]);let Ok(mut ch)=c.spawn()else{break 's 1};ch.wait().map_or(1,|s|s.code().unwrap_or(1))}));
    std::process::ExitCode::SUCCESS
}
