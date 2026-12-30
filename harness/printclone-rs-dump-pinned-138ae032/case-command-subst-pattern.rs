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
    let __sh_case0 = "word".to_string();
    if __sh_fnmatch(&(format!("{}", {let o=std::process::Command::new("echo").args(["pattern"]).output();
        match o{Ok(o)=>String::from_utf8_lossy(&o.stdout).trim_end_matches('\n').to_string(),Err(_)=>String::new()
        }})).trim_end_matches('\n').to_string(), &__sh_case0) {
        print!("matched\n");
    } else {
    }
    std::process::ExitCode::SUCCESS
}
