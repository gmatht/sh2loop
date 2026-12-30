use std::sync::Mutex;

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

fn __sh_sink(b: &[u8]) {
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

fn main() -> std::process::ExitCode {
    let result = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    { let __sh_c = "import re\nname = \"world\"\nprint(f'Hello, {name}!')\n".to_string(); __sh_sink(__sh_c.as_bytes()); }
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    print!("heredoc content=[{}]\n", result);
    std::process::ExitCode::SUCCESS
}
