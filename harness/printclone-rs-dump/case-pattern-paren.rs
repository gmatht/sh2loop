thread_local! { #[allow(non_upper_case_globals)] static __SHV_arch: std::cell::RefCell<String> = const { std::cell::RefCell::new(String::new()) }; }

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

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    shv!(__SHV_arch, |v| *v.borrow_mut() = "x86_64".to_string());
    let mut cpu = if (__sh_match_simple("i*86", &shv!(__SHV_arch, |v| v.borrow().clone()))) || (shv!(__SHV_arch, |v| v.borrow().clone()) == "x86_64") { "pc".to_string() } else { "unknown".to_string() };
    print!("cpu=[{}]\n", cpu);
    shv!(__SHV_arch, |v| *v.borrow_mut() = "arm64".to_string());
    cpu = if (__sh_match_simple("i*86", &shv!(__SHV_arch, |v| v.borrow().clone()))) || (shv!(__SHV_arch, |v| v.borrow().clone()) == "x86_64") { "pc".to_string() } else { "unknown".to_string() };
    print!("unknown: cpu=[{}]\n", cpu);
    std::process::ExitCode::SUCCESS
}
