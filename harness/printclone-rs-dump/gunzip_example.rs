fn __sh_q(s: &str) -> String { format!("'{}'", s.replace('\'', "'\\''")) }

fn main() -> std::process::ExitCode {
    let _ = {let mut c = std::process::Command::new("bash");
    c.args(["-c", &format!("{} > {}", format!("{} < {}", "'gunzip'", __sh_q("/usr/share/man/uk/man1/w.1.gz")), __sh_q("/tmp/w.1"))]);
    let _ = std::io::Write::flush(&mut std::io::stdout());
    (c).spawn().map_or(1, |mut ch| ch.wait().map_or(1, |s| s.code().unwrap_or(1)))}; 
    print!("Decompressed man page\n");
    println!("exit: {}", (0));
    std::process::ExitCode::SUCCESS
}
