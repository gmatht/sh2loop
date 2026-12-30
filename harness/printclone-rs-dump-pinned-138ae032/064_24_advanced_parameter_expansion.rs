fn __sh_match_class_ch(pat: &str, t: &[char]) -> bool {
    let p: Vec<char> = pat.split('\0').next().unwrap_or(pat).chars().collect();
    fn one(p: &[char], pi: usize, c: char) -> Option<usize> {
        match *p.get(pi)? {
            '*' => None,
            '?' => Some(pi + 1),
            '[' => {
                let mut j = pi + 1;
                let neg = j < p.len() && (p[j] == '!' || p[j] == '^');
                j += neg as usize;
                let (mut hit, mut first) = (false, true);
                while j < p.len() && (p[j] != ']' || first) {
                    let step = if j + 2 < p.len() && p[j + 1] == '-' && p[j + 2] != ']' { 3 } else { 1 };
                    if p[j] <= c && c <= p[j + step - 1] { hit = true; }
                    first = false; j += step;
                }
                if hit != neg { Some(if j < p.len() { j + 1 } else { j }) } else { None }
            }
            ch => if ch == c { Some(pi + 1) } else { None },
        }
    }
    let (mut pi, mut ti, mut star, mut mark) = (0usize, 0usize, usize::MAX, 0usize);
    while ti < t.len() {
        if let Some(next) = one(&p, pi, t[ti]) { pi = next; ti += 1; }
        else if p.get(pi) == Some(&'*') { star = pi; mark = ti; pi += 1; }
        else if star != usize::MAX { pi = star + 1; mark += 1; ti = mark; }
        else { return false; }
    }
    while p.get(pi) == Some(&'*') { pi += 1; }
    pi == p.len()
}

fn __sh_replace(s: &str, pat0: &str, repl: &str, all: bool, m: fn(&str, &[char]) -> bool) -> String {
    let (anchored_s, anchored_e) = (pat0.starts_with('#'), pat0.starts_with('%'));
    let pat = pat0.trim_start_matches('#').trim_start_matches('%');
    let ch: Vec<char> = s.chars().collect();
    let n = ch.len();
    let (mut out, mut i, mut done) = (String::new(), 0usize, false);
    while i <= n && !(anchored_s && i > 0) {
        let hit = (i..=n).rev().find(|&e| m(pat, &ch[i..e])).filter(|&e| !anchored_e || e == n);
        match hit {
            Some(e) => {
                out.push_str(repl);
                i = if e > i { e } else { if i < n { out.push(ch[i]); i + 1 } else { i } };
                done = true;
                if !all { out.extend(&ch[i..]); break; }
                if i >= n { break; }
            }
            None => {
                if i < n { out.push(ch[i]); }
                i += 1;
            }
        }
    }
    if done { out } else { s.into() }
}

fn main() -> std::process::ExitCode {
    let __sh_arg = |i: usize| std::env::args().nth(i + 1).unwrap_or_default();
    let input = { let __sh_value = __sh_arg(0); if __sh_value.is_empty() { "default_value".to_string() } else { __sh_value.to_string() } };
    let sanitized = __sh_replace(&input.clone(), "[^a-zA-Z0-9]", "_", true, __sh_match_class_ch);
    let uppercase = sanitized.clone().to_uppercase();
    println!("Input: '{}' -> Sanitized: '{}' -> Uppercase: '{}'", input, sanitized, uppercase);
    std::process::ExitCode::SUCCESS
}
