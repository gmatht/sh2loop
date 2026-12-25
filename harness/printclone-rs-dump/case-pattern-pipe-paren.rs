fn __sh_match_simple(pat: &str, s: &str) -> bool {
    let pat = pat.split('\0').next().unwrap_or(pat);
    let p: Vec<char> = pat.chars().collect();
    let t: Vec<char> = s.chars().collect();
    let (mut pi, mut ti, mut star, mut mark) = (0usize, 0usize, usize::MAX, 0usize);
    while ti < t.len() {
        if pi < p.len() && p[pi] == '*' { star = pi; mark = ti; pi += 1; }
        else if pi < p.len() && (p[pi] == '?' || p[pi] == t[ti]) { pi += 1; ti += 1; }
        else if star != usize::MAX { pi = star + 1; mark += 1; ti = mark; }
        else { return false; }
    }
    p[pi..].iter().all(|&c| c == '*')
}

fn main() -> std::process::ExitCode {
    let mut cpu = String::new();
    if (__sh_match_simple("i*86", &std::env::var("arch").unwrap_or_default())) || (std::env::var("arch").unwrap_or_default() == "x86_64") {
        cpu = std::env::var("basic_machine").unwrap_or_default();
    } else {
    }
    print!("cpu=[{}]\n", cpu);
    std::process::ExitCode::SUCCESS
}
