#![allow(non_upper_case_globals)]
use std::cell::RefCell;

thread_local! {
static __SHV___sh2_casesubj_0_: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV___sh2_casesubj_1_: RefCell<String> = const { RefCell::new(String::new()) };
}

fn __sh_match_class(pat: &str, s: &str) -> bool {
    let pat = pat.split('\0').next().unwrap_or(pat);
    let p: Vec<char> = pat.chars().collect();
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
    let t: Vec<char> = s.chars().collect();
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

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    shv!(__SHV___sh2_casesubj_1_, |v| *v.borrow_mut() = format!("{}", std::env::var("var").unwrap_or_default().chars().map(|__sh_ch| match "ABCDEFGHIJKLMNOPQRSTUVWXYZ".chars().position(|__sh_from_ch| __sh_from_ch == __sh_ch) { Some(i) => "abcdefghijklmnopqrstuvwxyz".chars().nth(i.min(25)).unwrap_or(__sh_ch), None => __sh_ch }).collect::<String>()));
    if __sh_match_class("*[0-9]*", &shv!(__SHV___sh2_casesubj_1_, |v| v.borrow().clone())) {
        shv!(__SHV___sh2_casesubj_0_, |v| *v.borrow_mut() = format!("{}", std::env::var("var").unwrap_or_default().to_lowercase()));
        if shv!(__SHV___sh2_casesubj_0_, |v| v.borrow().clone()).contains("pattern") {
            print!("Double nested pattern\n");
        } else {
            print!("Single nested pattern\n");
        }
    } else {
        print!("No numbers\n");
    }
    std::process::ExitCode::SUCCESS
}
