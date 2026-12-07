fn __sh_capture_rc(cmd: &str) -> String {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]).stdout(std::process::Stdio::piped());
    let Ok(mut ch) = c.spawn() else { return String::new() };
    let mut out = Vec::new();
    if let Some(mut so) = ch.stdout.take() { let _ = std::io::Read::read_to_end(&mut so, &mut out); }
    let _ = ch.wait();
    let s = String::from_utf8_lossy(&out).trim_end_matches('\n').to_string();
    s
}

fn __sh_fnmatch(pat: &str, s: &str) -> bool {
    let pat = pat.split('\0').next().unwrap_or(pat);
    let p: Vec<char> = pat.chars().collect();
    let t: Vec<char> = s.chars().collect();
    fn m(p: &[char], t: &[char]) -> bool {
        if p.is_empty() { return t.is_empty(); }
        match p[0] {
            '*' => {
                for i in 0..=t.len() { if m(&p[1..], &t[i..]) { return true; } }
                false
            }
            '?' => !t.is_empty() && m(&p[1..], &t[1..]),
            c => !t.is_empty() && t[0] == c && m(&p[1..], &t[1..]),
        }
    }
    m(&p, &t)
}

fn main() -> std::process::ExitCode {
    let __sh_case0 = std::env::var("prev").unwrap_or_default();
    if __sh_fnmatch(&(format!("{}", __sh_capture_rc(&"echo \"foo|bar\""))).trim_end_matches('\n').to_string(), &__sh_case0) {
        print!("matched\n");
    } else {
    }
    std::process::ExitCode::SUCCESS
}
