#![allow(non_upper_case_globals)]
use std::cell::{Cell, RefCell};


thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
static __SHV_f1: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_f2: RefCell<String> = const { RefCell::new(String::new()) };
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
            c if (c == '@' || c == '?' || c == '*' || c == '+' || c == '!')
                && p.len() > 1 && p[1] == '(' => {
                let mut depth = 1;
                let mut j = 2;
                let mut alts: Vec<Vec<char>> = Vec::new();
                let mut cur: Vec<char> = Vec::new();
                while j < p.len() && depth > 0 {
                    match p[j] {
                        '(' => { depth += 1; cur.push(p[j]); }
                        ')' => {
                            depth -= 1;
                            if depth == 0 {
                                alts.push(cur.clone());
                            } else { cur.push(p[j]); }
                        }
                        '|' if depth == 1 => { alts.push(std::mem::take(&mut cur)); }
                        ch => cur.push(ch),
                    }
                    j += 1;
                }
                if depth != 0 { return false; }
                let rest = &p[j..];
                match c {
                    '@' => {
                        for a in &alts {
                            let mut joined = a.clone();
                            joined.extend_from_slice(rest);
                            if m(&joined, t) { return true; }
                        }
                        false
                    }
                    '?' => {
                        if m(rest, t) { return true; }
                        for a in &alts {
                            let mut joined = a.clone();
                            joined.extend_from_slice(rest);
                            if m(&joined, t) { return true; }
                        }
                        false
                    }
                    '*' => {
                        if m(rest, t) { return true; }
                        for a in &alts {
                            for i in 1..=t.len() {
                                if m(a, &t[..i]) && m(p, &t[i..]) { return true; }
                            }
                        }
                        false
                    }
                    '+' => {
                        for a in &alts {
                            for i in 1..=t.len() {
                                if m(a, &t[..i]) && m(p, &t[i..]) { return true; }
                            }
                        }
                        false
                    }
                    _ => {
                        for i in 0..=t.len() {
                            if m(rest, &t[i..]) {
                                let mut ok = true;
                                for a in &alts {
                                    if m(a, &t[..i]) { ok = false; break; }
                                }
                                if ok { return true; }
                            }
                        }
                        false
                    }
                }
            }
            c => !t.is_empty() && t[0] == c && m(&p[1..], &t[1..]),
        }
    }
    m(&p, &t)
}

fn __sh_regex(text: &str, pat: &str, flags: &str) -> Option<bool> {
    let pat = if flags.contains('i') { format!("(?i){pat}") } else { pat.to_string() };
    match regex::Regex::new(&pat) {
        Ok(re) => Some(re.is_match(text)),
        Err(_) => None,
    }
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    print!("== [[ pattern and regex ]]\n");
    { let __sh_buf = __sh_fnmatch("*.txt", "file.txt"); __SH_RC.set(if __sh_buf { 0 } else { 1 }); if __sh_buf {
        print!("pattern-match\n");
    }
    }
    { let __sh_buf = { let __sh_mapped = __sh_regex("file.txt", "^file\\.[a-z]+$", ""); match __sh_mapped { Some(__sh_mapped) => __sh_mapped, None => { __SH_RC.set(2); false } } }; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if __sh_buf {
        print!("regex-match\n");
    }
    }
    print!("== extglob ==\n");
    shv!(__SHV_f1, |v| *v.borrow_mut() = "file.js".to_string());
    shv!(__SHV_f2, |v| *v.borrow_mut() = "thing.min.js".to_string());
    { let __sh_buf = __sh_fnmatch("!(*.min).js", "file.js"); __SH_RC.set(if __sh_buf { 0 } else { 1 }); if __sh_buf {
        print!("f1-ok\n");
    }
    }
    { let __sh_buf = __sh_fnmatch("!(*.min).js", "thing.min.js"); __SH_RC.set(if __sh_buf { 0 } else { 1 }); if !__sh_buf {
        print!("f2-filtered\n");
    }
    }
    print!("== nocasematch ==\n");
    { let __sh_buf = __sh_fnmatch(&"foo".to_lowercase(), &"Foo".to_lowercase()); __SH_RC.set(if __sh_buf { 0 } else { 1 }); if __sh_buf {
        print!("ci-match\n");
        __SH_RC.set(0);
    }
    }
    std::process::ExitCode::from(__SH_RC.get() as u8)
}
