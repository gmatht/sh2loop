#![allow(non_upper_case_globals)]
use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};
use std::cell::RefCell;
use std::collections::BTreeMap;

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);
static __SH_STDIN: Mutex<Option<Box<dyn std::io::Read + Send>>> = Mutex::new(None);
static __SH_STDIN_PATH: Mutex<Option<std::path::PathBuf>> = Mutex::new(None);

static __SH_TRAPS: Mutex<Vec<String>> = Mutex::new(Vec::new());

static __SH_ARITH_ERR: AtomicBool = AtomicBool::new(false);
static __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);

thread_local! {
static __SH_OUTFILE_TL: RefCell<Option<std::fs::File>> = const { RefCell::new(None) };
static __SHV_DEBUG: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_LOG_LEVEL: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV___ps_tmp0: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV___ps_tmp1: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV___ps_tmp2: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV___ps_tmp3: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV___ps_tmp4: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV___ps_tmp5: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_basename: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_config: RefCell<BTreeMap<String, String>> = const { RefCell::new(BTreeMap::new()) };
static __SHV_extension: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_file: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_first_half: RefCell<Vec<String>> = const { RefCell::new(Vec::new()) };
static __SHV_gid: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_home: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_info: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_last_half: RefCell<Vec<String>> = const { RefCell::new(Vec::new()) };
static __SHV_lowercase: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_middle: RefCell<Vec<String>> = const { RefCell::new(Vec::new()) };
static __SHV_numbers: RefCell<Vec<i64>> = const { RefCell::new(Vec::new()) };
static __SHV_pass: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_result: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_shell: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_uid: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_user: RefCell<String> = const { RefCell::new(String::new()) };
}

fn __sh_q(s: &str) -> String { format!("'{}'", s.replace('\'', "'\\''")) }

fn __sh_wq(ws: &[&str]) -> String {
    ws.iter().map(|w| __sh_q(w)).collect::<Vec<_>>().join(" ")
}

fn __sh_exec_child(mut c: std::process::Command, input: Option<&[u8]>) -> (Vec<u8>, i32) {
    use std::io::{Read, Write};
    use std::process::Stdio;
    let path = __SH_STDIN_PATH.lock().unwrap().clone();
    let mut data = input.map(<[u8]>::to_vec);
    if data.is_none() && path.is_none() {
        data = __SH_STDIN.lock().unwrap().take().map(|r| r.bytes().map_while(Result::ok).collect());
    }
    if __SH_OUT.lock().unwrap().is_some() || __SH_OUTFILE_TL.with(|v| v.borrow().is_some()) { c.stdout(Stdio::piped()); } else { let _ = std::io::stdout().flush(); }
    if let (None, Some(p)) = (&data, &path) { if let Ok(f) = std::fs::File::open(p) { c.stdin(Stdio::from(f)); } }
    if data.is_some() { c.stdin(Stdio::piped()); }
    let Ok(mut ch) = c.spawn() else { return (Vec::new(), 1) };
    if let (Some(d), Some(mut si)) = (&data, ch.stdin.take()) { let _ = si.write_all(d); }
    ch.wait_with_output().map_or((Vec::new(), 1), |o| (o.stdout, o.status.code().unwrap_or(1)))
}

fn __sh_capture_rc(cmd: &str) -> String {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]).stdout(std::process::Stdio::piped());
    let (out, _) = __sh_exec_child(c, None);
    String::from_utf8_lossy(&out).trim_end_matches('\n').to_string()
}

fn __sh_spawn(cmd: &str, input: Option<&[u8]>) -> i32 {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]);
    let (out, rc) = __sh_exec_child(c, input);
    __sh_sink(&out);
    rc
}

fn __sh_read_fields(line: &str, ifs: &str, n: usize) -> Vec<String> { let ch: Vec<char> = line.chars().collect(); let sep = |c: char| ifs.contains(c); let ws = ifs.chars().all(|c| c == ' ' || c == '\t' || c == '\n'); if n <= 1 || ifs.is_empty() { return vec![line.to_string()]; } let mut fields: Vec<String> = Vec::new(); let mut i = 0; while i < ch.len() && sep(ch[i]) { i += 1; } while fields.len() < n - 1 && i < ch.len() { let start = i; while i < ch.len() && !sep(ch[i]) { i += 1; } fields.push(ch[start..i].iter().collect()); if i >= ch.len() { break; } i += 1; if ws { while i < ch.len() && sep(ch[i]) { i += 1; } } } fields.push(ch[i.min(ch.len())..].iter().collect()); fields }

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

fn __sh_glob(pat: &str) -> Vec<String> {
    fn gm(p: &[u8], t: &[u8]) -> bool { if p.is_empty() { return t.is_empty(); } match p[0] { b'*' => (0..=t.len()).any(|i| gm(&p[1..], &t[i..])), b'?' => !t.is_empty() && gm(&p[1..], &t[1..]), c => !t.is_empty() && t[0] == c && gm(&p[1..], &t[1..]) } }
    let (d, b) = match pat.rfind('/') { Some(i) => (&pat[..=i], &pat[i + 1..]), None => ("", pat) };
    let mut h: Vec<String> = std::fs::read_dir(if d.is_empty() { "." } else { d }).map(|r| r.flatten().filter_map(|e| { let n = e.file_name().to_string_lossy().into_owned(); ((!n.starts_with('.') || b.starts_with('.')) && gm(b.as_bytes(), n.as_bytes())).then(|| format!("{}{}", d, n)) }).collect()).unwrap_or_default();
    if h.is_empty() { return vec![pat.to_string()]; } h.sort(); h.dedup(); h
}

fn __sh_hostname() -> String {
    if let Ok(h) = std::env::var("HOSTNAME") { return h; }
    std::fs::read_to_string("/proc/sys/kernel/hostname")
        .map(|s| s.trim_end().to_string()).unwrap_or_default()
}

fn __sh_regex(text: &str, pat: &str, flags: &str) -> Option<bool> {
    let pat = if flags.contains('i') { format!("(?i){pat}") } else { pat.to_string() };
    match regex::Regex::new(&pat) {
        Ok(re) => Some(re.is_match(text)),
        Err(_) => None,
    }
}

fn __sh_mktemp() -> String {
    let t = format!("{}/tmp.XXXXXX", std::env::temp_dir().display());
    let b = t.trim_end_matches('X'); let n = t.len() - b.len();
    for i in 0..100000u64 { let s = format!("{}{:0w$x}", b, (std::process::id() as u64 + i * 0x9E37) & ((1u64 << (4 * n.min(16))) - 1), w = n);
        if (std::fs::File::create_new(&s).map(|_| ())).is_ok() { return s; } }
    String::new()
}

fn __sh_sink(b: &[u8]) {
    if __SH_OUTFILE_TL.with(|v| v.borrow_mut().as_mut().is_some_and(|f| { let _ = std::io::Write::write_all(f, b); true })) { return; }
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

fn __sh_regex_rc(t: &str, p: &str, f: &str) -> bool {
    match __sh_regex(t, p, f) {
        Some(m) => m,
        None => {  false }
    }
}

fn __sh_cutat_last(s: &str, d: &str, head: bool) -> String {
    match s.rfind(d) { Some(i) => if head { s[..i].to_string() } else { s[i + d.len()..].to_string() }, None => s.to_string() }
}

fn __sh_num_of(s: &str) -> i64 {
    s.trim().parse::<i64>().unwrap_or(0)
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn __sh_arith_str_norc(v: String) -> String {
    if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { String::new() } else { v }
}

fn main() -> std::process::ExitCode {
    let __sh_arg = |i: usize| std::env::args().nth(i + 1).unwrap_or_default();
    shv!(__SHV___ps_tmp1, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    {
        let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create(&shv!(__SHV___ps_tmp1, |v| v.borrow().clone())).unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
        shv!(__SHV___ps_tmp0, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
        {
            let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
            __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create(&shv!(__SHV___ps_tmp0, |v| v.borrow().clone())).unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
            let __sh_pbuf0: Vec<u8> = Vec::new();
            let _ = __sh_spawn(&format!("{}|{}", "'grep' '-v' '^#' '/etc/passwd'", "'cut' '-d' ':' '-f' '1'"),Some(&__sh_pbuf0)); 
            __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
        }
        let __ps_saved_rc = (__sh_spawn(&__sh_wq(&["sort", &*(shv!(__SHV___ps_tmp0, |v| v.borrow().clone()))]),None));
        {
            let mut __sh_status: i32 = 0;
            let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
                std::io::ErrorKind::NotFound => "No such file or directory".into(),
                std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
                std::io::ErrorKind::AlreadyExists => "File exists".into(),
                std::io::ErrorKind::IsADirectory => "Is a directory".into(),
                std::io::ErrorKind::NotADirectory => "Not a directory".into(),
                _ => __e.to_string() } };
            for __sh_path in &vec![shv!(__SHV___ps_tmp0, |v| v.borrow().clone())] {
                match std::fs::symlink_metadata(__sh_path) {
                    Ok(__sh_mapped) => {
                if __sh_mapped.is_dir() {
                    eprintln!("rm: cannot remove '{}': Is a directory", __sh_path);
                    __sh_status = 1;
                    continue;
                }
                let __sh_res = std::fs::remove_file(__sh_path);
                        if let Err(__sh_err) = __sh_res {
                            if __sh_err.kind() == std::io::ErrorKind::NotFound { /* -f: a missing path is not an error */ } else {
                                eprintln!("rm: cannot remove '{}': {}", __sh_path, err_text(&__sh_err));
                                __sh_status = 1;
                            }
                        }
                    }
                    Err(__sh_err) => {
                            if __sh_err.kind() == std::io::ErrorKind::NotFound { /* -f: a missing path is not an error */ } else {
                                eprintln!("rm: cannot remove '{}': {}", __sh_path, err_text(&__sh_err));
                                __sh_status = 1;
                            }
                    }
                }
            }
        }
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
    }
    shv!(__SHV___ps_tmp3, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    {
        let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create(&shv!(__SHV___ps_tmp3, |v| v.borrow().clone())).unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
        shv!(__SHV___ps_tmp2, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
        {
            let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
            __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create(&shv!(__SHV___ps_tmp2, |v| v.borrow().clone())).unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
            let __sh_pbuf1: Vec<u8> = Vec::new();
            let _ = __sh_spawn(&format!("{}|{}", "'grep' '-v' '^#' '/etc/group'", "'cut' '-d' ':' '-f' '1'"),Some(&__sh_pbuf1)); 
            __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
        }
        let __ps_saved_rc = (__sh_spawn(&__sh_wq(&["sort", &*(shv!(__SHV___ps_tmp2, |v| v.borrow().clone()))]),None));
        {
            let mut __sh_status: i32 = 0;
            let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
                std::io::ErrorKind::NotFound => "No such file or directory".into(),
                std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
                std::io::ErrorKind::AlreadyExists => "File exists".into(),
                std::io::ErrorKind::IsADirectory => "Is a directory".into(),
                std::io::ErrorKind::NotADirectory => "Not a directory".into(),
                _ => __e.to_string() } };
            for __sh_path in &vec![shv!(__SHV___ps_tmp2, |v| v.borrow().clone())] {
                match std::fs::symlink_metadata(__sh_path) {
                    Ok(__sh_mapped) => {
                if __sh_mapped.is_dir() {
                    eprintln!("rm: cannot remove '{}': Is a directory", __sh_path);
                    __sh_status = 1;
                    continue;
                }
                let __sh_res = std::fs::remove_file(__sh_path);
                        if let Err(__sh_err) = __sh_res {
                            if __sh_err.kind() == std::io::ErrorKind::NotFound { /* -f: a missing path is not an error */ } else {
                                eprintln!("rm: cannot remove '{}': {}", __sh_path, err_text(&__sh_err));
                                __sh_status = 1;
                            }
                        }
                    }
                    Err(__sh_err) => {
                            if __sh_err.kind() == std::io::ErrorKind::NotFound { /* -f: a missing path is not an error */ } else {
                                eprintln!("rm: cannot remove '{}': {}", __sh_path, err_text(&__sh_err));
                                __sh_status = 1;
                            }
                    }
                }
            }
        }
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
    }
    let __ps_saved_rc = (__sh_spawn(&__sh_wq(&["diff", &*(shv!(__SHV___ps_tmp1, |v| v.borrow().clone())), &*(shv!(__SHV___ps_tmp3, |v| v.borrow().clone()))]),None));
    {
        let mut __sh_status: i32 = 0;
        let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
            std::io::ErrorKind::NotFound => "No such file or directory".into(),
            std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
            std::io::ErrorKind::AlreadyExists => "File exists".into(),
            std::io::ErrorKind::IsADirectory => "Is a directory".into(),
            std::io::ErrorKind::NotADirectory => "Not a directory".into(),
            _ => __e.to_string() } };
        for __sh_path in &vec![shv!(__SHV___ps_tmp1, |v| v.borrow().clone()), shv!(__SHV___ps_tmp3, |v| v.borrow().clone())] {
            match std::fs::symlink_metadata(__sh_path) {
                Ok(__sh_mapped) => {
            if __sh_mapped.is_dir() {
                eprintln!("rm: cannot remove '{}': Is a directory", __sh_path);
                __sh_status = 1;
                continue;
            }
            let __sh_res = std::fs::remove_file(__sh_path);
                    if let Err(__sh_err) = __sh_res {
                        if __sh_err.kind() == std::io::ErrorKind::NotFound { /* -f: a missing path is not an error */ } else {
                            eprintln!("rm: cannot remove '{}': {}", __sh_path, err_text(&__sh_err));
                            __sh_status = 1;
                        }
                    }
                }
                Err(__sh_err) => {
                        if __sh_err.kind() == std::io::ErrorKind::NotFound { /* -f: a missing path is not an error */ } else {
                            eprintln!("rm: cannot remove '{}': {}", __sh_path, err_text(&__sh_err));
                            __sh_status = 1;
                        }
                }
            }
        }
    }
    print!("Files:  file_a_1..10.txt file_a_1..10.log file_a_1..10.dat file_a_20.txt file_a_20.log file_a_20.dat file_a_30..40.txt file_a_30..40.log file_a_30..40.dat file_b_1..10.txt file_b_1..10.log file_b_1..10.dat file_b_20.txt file_b_20.log file_b_20.dat file_b_30..40.txt file_b_30..40.log file_b_30..40.dat file_c_1..10.txt file_c_1..10.log file_c_1..10.dat file_c_20.txt file_c_20.log file_c_20.dat file_c_30..40.txt file_c_30..40.log file_c_30..40.dat file_d_1..10.txt file_d_1..10.log file_d_1..10.dat file_d_20.txt file_d_20.log file_d_20.dat file_d_30..40.txt file_d_30..40.log file_d_30..40.dat file_e_1..10.txt file_e_1..10.log file_e_1..10.dat file_e_20.txt file_e_20.log file_e_20.dat file_e_30..40.txt file_e_30..40.log file_e_30..40.dat file_f_1..10.txt file_f_1..10.log file_f_1..10.dat file_f_20.txt file_f_20.log file_f_20.dat file_f_30..40.txt file_f_30..40.log file_f_30..40.dat file_g_1..10.txt file_g_1..10.log file_g_1..10.dat file_g_20.txt file_g_20.log file_g_20.dat file_g_30..40.txt file_g_30..40.log file_g_30..40.dat file_h_1..10.txt file_h_1..10.log file_h_1..10.dat file_h_20.txt file_h_20.log file_h_20.dat file_h_30..40.txt file_h_30..40.log file_h_30..40.dat file_i_1..10.txt file_i_1..10.log file_i_1..10.dat file_i_20.txt file_i_20.log file_i_20.dat file_i_30..40.txt file_i_30..40.log file_i_30..40.dat file_j_1..10.txt file_j_1..10.log file_j_1..10.dat file_j_20.txt file_j_20.log file_j_20.dat file_j_30..40.txt file_j_30..40.log file_j_30..40.dat file_k_1..10.txt file_k_1..10.log file_k_1..10.dat file_k_20.txt file_k_20.log file_k_20.dat file_k_30..40.txt file_k_30..40.log file_k_30..40.dat file_l_1..10.txt file_l_1..10.log file_l_1..10.dat file_l_20.txt file_l_20.log file_l_20.dat file_l_30..40.txt file_l_30..40.log file_l_30..40.dat file_m_1..10.txt file_m_1..10.log file_m_1..10.dat file_m_20.txt file_m_20.log file_m_20.dat file_m_30..40.txt file_m_30..40.log file_m_30..40.dat file_n_1..10.txt file_n_1..10.log file_n_1..10.dat file_n_20.txt file_n_20.log file_n_20.dat file_n_30..40.txt file_n_30..40.log file_n_30..40.dat file_o_1..10.txt file_o_1..10.log file_o_1..10.dat file_o_20.txt file_o_20.log file_o_20.dat file_o_30..40.txt file_o_30..40.log file_o_30..40.dat file_p_1..10.txt file_p_1..10.log file_p_1..10.dat file_p_20.txt file_p_20.log file_p_20.dat file_p_30..40.txt file_p_30..40.log file_p_30..40.dat file_q_1..10.txt file_q_1..10.log file_q_1..10.dat file_q_20.txt file_q_20.log file_q_20.dat file_q_30..40.txt file_q_30..40.log file_q_30..40.dat file_r_1..10.txt file_r_1..10.log file_r_1..10.dat file_r_20.txt file_r_20.log file_r_20.dat file_r_30..40.txt file_r_30..40.log file_r_30..40.dat file_s_1..10.txt file_s_1..10.log file_s_1..10.dat file_s_20.txt file_s_20.log file_s_20.dat file_s_30..40.txt file_s_30..40.log file_s_30..40.dat file_t_1..10.txt file_t_1..10.log file_t_1..10.dat file_t_20.txt file_t_20.log file_t_20.dat file_t_30..40.txt file_t_30..40.log file_t_30..40.dat file_u_1..10.txt file_u_1..10.log file_u_1..10.dat file_u_20.txt file_u_20.log file_u_20.dat file_u_30..40.txt file_u_30..40.log file_u_30..40.dat file_v_1..10.txt file_v_1..10.log file_v_1..10.dat file_v_20.txt file_v_20.log file_v_20.dat file_v_30..40.txt file_v_30..40.log file_v_30..40.dat file_w_1..10.txt file_w_1..10.log file_w_1..10.dat file_w_20.txt file_w_20.log file_w_20.dat file_w_30..40.txt file_w_30..40.log file_w_30..40.dat file_x_1..10.txt file_x_1..10.log file_x_1..10.dat file_x_20.txt file_x_20.log file_x_20.dat file_x_30..40.txt file_x_30..40.log file_x_30..40.dat file_y_1..10.txt file_y_1..10.log file_y_1..10.dat file_y_20.txt file_y_20.log file_y_20.dat file_y_30..40.txt file_y_30..40.log file_y_30..40.dat file_z_1..10.txt file_z_1..10.log file_z_1..10.dat file_z_20.txt file_z_20.log file_z_20.dat file_z_30..40.txt file_z_30..40.log file_z_30..40.dat\n");
    let name = "John Doe";
    println!("Hello {}", "John_Doe");
    println!("Length: {}", (name.len() as i64).to_string());
    println!("First: {}", name.chars().skip((0) as usize).take((4) as usize).collect::<String>());
    println!("Last: {}", { let __sh_rev: Vec<char> = name.chars().collect(); __sh_rev.iter().rev().take(3).rev().collect::<String>() });
    let __sh_case2 = __sh_arg(0);
    if __sh_match_class_ch("[a-z]*", &__sh_case2.chars().collect::<Vec<_>>()) {
        print!("Lowercase start\n");
    } else if __sh_match_class_ch("[A-Z]*", &__sh_case2.chars().collect::<Vec<_>>()) {
        print!("Uppercase start\n");
    } else if __sh_match_class_ch("[0-9]*", &__sh_case2.chars().collect::<Vec<_>>()) {
        print!("Number start\n");
    } else if __sh_match_class_ch("?", &__sh_case2.chars().collect::<Vec<_>>()) {
        print!("Single character\n");
    } else if true {
        print!("Something else\n");
    } else {
    }
    let mut i = __sh_arith_str_norc((2).to_string());
    let __sh_arith_value3 = ({ let __sh_old = __sh_num_of(&i); i = (__sh_old +1).to_string(); __sh_old } + { i = (__sh_num_of(&i) +1).to_string(); __sh_num_of(&i) }).to_string();
    let j = __sh_arith_value3.clone();
    { let __sh_value = __sh_arith_value3; let __sh_num = __sh_num_of(&__sh_value); let _ = if __sh_num != 0 { 0 } else { 1 }; __sh_value };
    println!("i={}, j={}", i, j);
    shv!(__SHV_config, |v| { v.borrow_mut().insert("user".to_string(), "admin".to_string()); });
    shv!(__SHV_config, |v| { v.borrow_mut().insert("host".to_string(), "localhost".to_string()); });
    shv!(__SHV_config, |v| { v.borrow_mut().insert("port".to_string(), "8080".to_string()); });
    let _ = __sh_spawn(&format!("{} > {}", "'cat'", __sh_q("config.txt")),Some("User: $USER\nHost: ${HOSTNAME:-localhost}\nPath: $PWD\n".as_bytes())); 
    shv!(__SHV___ps_tmp4, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    {
        let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create(&shv!(__SHV___ps_tmp4, |v| v.borrow().clone())).unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
        let __sh_pbuf4: Vec<u8> = Vec::new();
        let _ = __sh_spawn(&format!("{}|{}", "'cut' '-d' ':' '-f' '1' '/etc/passwd'", "'sort'"),Some(&__sh_pbuf4)); 
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
    }
    shv!(__SHV___ps_tmp5, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    {
        let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create(&shv!(__SHV___ps_tmp5, |v| v.borrow().clone())).unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
        let __sh_pbuf5: Vec<u8> = Vec::new();
        let _ = __sh_spawn(&format!("{}|{}", "'cut' '-d' ':' '-f' '3' '/etc/passwd'", "'sort' '-n'"),Some(&__sh_pbuf5)); 
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
    }
    let __sh_pbuf6: Vec<u8> = Vec::new();
    let __ps_saved_rc = (__sh_spawn(&format!("{}|{}", __sh_wq(&["paste", &*(shv!(__SHV___ps_tmp4, |v| v.borrow().clone())), &*(shv!(__SHV___ps_tmp5, |v| v.borrow().clone()))]), "'head' '-10'"),Some(&__sh_pbuf6)));
    {
        let mut __sh_status: i32 = 0;
        let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
            std::io::ErrorKind::NotFound => "No such file or directory".into(),
            std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
            std::io::ErrorKind::AlreadyExists => "File exists".into(),
            std::io::ErrorKind::IsADirectory => "Is a directory".into(),
            std::io::ErrorKind::NotADirectory => "Not a directory".into(),
            _ => __e.to_string() } };
        for __sh_path in &vec![shv!(__SHV___ps_tmp4, |v| v.borrow().clone()), shv!(__SHV___ps_tmp5, |v| v.borrow().clone())] {
            match std::fs::symlink_metadata(__sh_path) {
                Ok(__sh_mapped) => {
            if __sh_mapped.is_dir() {
                eprintln!("rm: cannot remove '{}': Is a directory", __sh_path);
                __sh_status = 1;
                continue;
            }
            let __sh_res = std::fs::remove_file(__sh_path);
                    if let Err(__sh_err) = __sh_res {
                        if __sh_err.kind() == std::io::ErrorKind::NotFound { /* -f: a missing path is not an error */ } else {
                            eprintln!("rm: cannot remove '{}': {}", __sh_path, err_text(&__sh_err));
                            __sh_status = 1;
                        }
                    }
                }
                Err(__sh_err) => {
                        if __sh_err.kind() == std::io::ErrorKind::NotFound { /* -f: a missing path is not an error */ } else {
                            eprintln!("rm: cannot remove '{}': {}", __sh_path, err_text(&__sh_err));
                            __sh_status = 1;
                        }
                }
            }
        }
    }
    if __sh_regex_rc(&__sh_arg(0).to_string(), "^[0-9]+$", "i") && (__sh_arg(1).to_lowercase() == "test".to_lowercase()) || (__sh_arg(1).to_lowercase() == "debug".to_lowercase()) {
        print!("Valid input\n");
    }
    {
        let mut __sh_status: i32 = 0;
        for __sh_path in &vec!["project/src/main/java".to_string(), "project/src/main/resources".to_string(), "project/src/test/java".to_string(), "project/src/test/resources".to_string(), "project/docs/api".to_string(), "project/docs/user".to_string(), "project/build/classes".to_string(), "project/build/lib".to_string()] {
            let __sh_res = if true { std::fs::create_dir_all(__sh_path) } else { std::fs::create_dir(__sh_path) };
            match __sh_res {
                Ok(_) => {
                    if false { println!("mkdir: created directory '{}'", __sh_path); }
                }
                Err(__sh_err) => {
                    // MEASURED shapes, which are NOT one format: this host's
                    // mkdir names the path on `File exists` and omits it on
                    // `Permission denied` / `No such file or directory`.
                    match __sh_err.kind() {
                        std::io::ErrorKind::AlreadyExists => eprintln!("mkdir: {}: File exists", __sh_path),
                        std::io::ErrorKind::PermissionDenied => eprintln!("mkdir: Permission denied"),
                        std::io::ErrorKind::NotFound => eprintln!("mkdir: No such file or directory"),
                        _ => eprintln!("mkdir: {}: {}", __sh_path, __sh_err),
                    }
                    __sh_status = 1;
                }
            }
        }
    }
    let filename = "my_file.txt".to_string();
    shv!(__SHV_basename, |v| *v.borrow_mut() = __sh_cutat_last(&(filename.clone()), ".", true));
    shv!(__SHV_extension, |v| *v.borrow_mut() = __sh_cutat_last(&(filename.clone()), ".", false));
    let mut uppercase = filename.clone().to_uppercase();
    shv!(__SHV_lowercase, |v| *v.borrow_mut() = filename.clone().to_lowercase());
    shv!(__SHV_result, |v| *v.borrow_mut() = {
    let __cap_oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let __cap_oldin = __SH_STDIN.lock().unwrap().take();
    {if !__SH_ARITH_WORD_FAIL.swap(false, Ordering::Relaxed){__sh_sink((((__sh_num_of(&__sh_capture_rc(&"(wc -l < /etc/passwd)")) + __sh_num_of(&__sh_capture_rc(&"(wc -l < /etc/group)")))).to_string()).as_bytes());__sh_sink(b"\n");}};
    *__SH_STDIN.lock().unwrap() = __cap_oldin;
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __cap_oldout);
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
});
    let __sh_pbuf7: Vec<u8> = Vec::new();
    let _ = __sh_spawn(&format!("{}|{}", format!("{}|{}", format!("{}|{}", "'grep' '-v' '^#' '/etc/passwd'", "'cut' '-d' ':' '-f' '1,3'"), "'sort' '-t' ':' '-k' '2' '-n'"), format!("{} 2> {}", format!("{} > {}", "'head' '-5'", __sh_q("users.txt")), __sh_q("errors.log"))),Some(&__sh_pbuf7)); 
    {
        let __oldin = __SH_STDIN.lock().unwrap().take();
        let __oldinp = __SH_STDIN_PATH.lock().unwrap().take();
        *__SH_STDIN.lock().unwrap() = Some(Box::new(std::fs::File::open("/etc/passwd").unwrap_or_else(|_| { let f = std::fs::File::open("/dev/null").unwrap(); f })));
        *__SH_STDIN_PATH.lock().unwrap() = Some(std::path::PathBuf::from("/etc/passwd"));
        while {
let (__sh_line, __sh_gotline) = {let mut br = std::io::BufReader::new(match __SH_STDIN.lock().unwrap().take() { Some(r) => r, None => Box::new(std::io::stdin()) });
let mut b: Vec<u8> = Vec::new();
use std::io::BufRead;
let n = br.read_until(b'\n', &mut b).unwrap_or(0);
*__SH_STDIN.lock().unwrap() = Some(Box::new(std::io::Cursor::new(br.buffer().to_vec())));
if b.last() == Some(&b'\n') { b.pop();
} (String::from_utf8_lossy(&b).to_string(), n > 0)};
let __sh_field: Vec<String> = __sh_read_fields(&__sh_line, ":", 7usize);
shv!(__SHV_user, |v| *v.borrow_mut() = __sh_field.get(0).cloned().unwrap_or_default());
shv!(__SHV_pass, |v| *v.borrow_mut() = __sh_field.get(1).cloned().unwrap_or_default());
shv!(__SHV_uid, |v| *v.borrow_mut() = __sh_field.get(2).cloned().unwrap_or_default());
shv!(__SHV_gid, |v| *v.borrow_mut() = __sh_field.get(3).cloned().unwrap_or_default());
shv!(__SHV_info, |v| *v.borrow_mut() = __sh_field.get(4).cloned().unwrap_or_default());
shv!(__SHV_home, |v| *v.borrow_mut() = __sh_field.get(5).cloned().unwrap_or_default());
shv!(__SHV_shell, |v| *v.borrow_mut() = __sh_field.get(6).cloned().unwrap_or_default());
__sh_gotline
} {
            if (shv!(__SHV_uid, |v| __sh_num_of(&v.borrow())) > 1000) && shv!(__SHV_shell, |v| v.borrow().clone()).to_lowercase() != "/bin/false".to_lowercase() {
                if __sh_regex_rc(&shv!(__SHV_home, |v| v.borrow().clone()).to_string(), "^/home/", "i") {
                    println!("User: {} (UID: {}) - {}", shv!(__SHV_user, |v| v.borrow().clone()), shv!(__SHV_uid, |v| v.borrow().clone()), shv!(__SHV_home, |v| v.borrow().clone()));
                }
            }
        }
        *__SH_STDIN.lock().unwrap() = __oldin;
        *__SH_STDIN_PATH.lock().unwrap() = __oldinp;
    }
    shv!(__SHV_numbers, |v| *v.borrow_mut() = vec![1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
    shv!(__SHV_middle, |v| *v.borrow_mut() = vec![{ let __sh_value = shv!(__SHV_numbers, |v| v.borrow().iter().map(|n| n.to_string()).collect::<Vec<String>>()); __sh_value[3.min(__sh_value.len())..7.min(__sh_value.len())].join(" ") }]);
    shv!(__SHV_first_half, |v| *v.borrow_mut() = vec![{ let __sh_value = shv!(__SHV_numbers, |v| v.borrow().iter().map(|n| n.to_string()).collect::<Vec<String>>()); __sh_value[0.min(__sh_value.len())..5.min(__sh_value.len())].join(" ") }]);
    shv!(__SHV_last_half, |v| *v.borrow_mut() = vec![shv!(__SHV_numbers, |v| v.borrow().iter().map(|n| n.to_string()).collect::<Vec<String>>()).get(5..).unwrap_or(&[]).join(" ")]);
    let __sh_items10 = [__sh_glob("*.txt"), __sh_glob("*.log"), __sh_glob("*.dat")].concat();
    let mut __sh_index11: usize = 0;
    loop {
    if !(__sh_index11 < __sh_items10.len()) { break; }
        shv!(__SHV_file, |v| *v.borrow_mut() = __sh_items10[__sh_index11].clone());
        let __sh_case12 = shv!(__SHV_file, |v| v.borrow().clone());
        if __sh_match_class_ch("*.txt", &__sh_case12.chars().collect::<Vec<_>>()) || __sh_match_class_ch("*.log", &__sh_case12.chars().collect::<Vec<_>>()) {
            println!("Text file: {}", shv!(__SHV_file, |v| v.borrow().clone()));
        } else if __sh_match_class_ch("*.dat", &__sh_case12.chars().collect::<Vec<_>>()) {
            println!("Data file: {}", shv!(__SHV_file, |v| v.borrow().clone()));
        } else if true {
            println!("Other file: {}", shv!(__SHV_file, |v| v.borrow().clone()));
        } else {
        }
    __sh_index11 += 1;
    }
    shv!(__SHV_DEBUG, |v| *v.borrow_mut() = "1".to_string());
    std::env::set_var("DEBUG", "1");
    shv!(__SHV_LOG_LEVEL, |v| *v.borrow_mut() = "verbose".to_string());
    std::env::set_var("LOG_LEVEL", "verbose");
    let __sh_sv13 = shv!(__SHV_DEBUG, |v| v.borrow().clone());
    shv!(__SHV_DEBUG, |v| *v.borrow_mut() = String::new());
    println!("Inner: LOG_LEVEL={}, DEBUG={}", shv!(__SHV_LOG_LEVEL, |v| v.borrow().clone()), { let __sh_value = shv!(__SHV_DEBUG, |v| v.borrow().clone()); if __sh_value.is_empty() { "unset".to_string() } else { __sh_value.to_string() } });
    shv!(__SHV_DEBUG, |v| *v.borrow_mut() = __sh_sv13);
    println!("Outer: LOG_LEVEL={}, DEBUG={}", shv!(__SHV_LOG_LEVEL, |v| v.borrow().clone()), shv!(__SHV_DEBUG, |v| v.borrow().clone()));
    let message = format!("Hello {} from {}", { let __sh_value = std::env::var("USER").unwrap_or_default(); if __sh_value.is_empty() { "guest".to_string() } else { __sh_value.to_string() } }, { let __sh_value = __sh_hostname(); if __sh_value.is_empty() { "localhost".to_string() } else { __sh_value.to_string() } });
    println!("{}", message);
    __SH_TRAPS.lock().unwrap().push("echo \"Cleaning up...\"; rm -f /tmp/064_hard_temp_*".to_string());
    let input = { let __sh_value = __sh_arg(0); if __sh_value.is_empty() { "default_value".to_string() } else { __sh_value.to_string() } };
    let sanitized = __sh_replace(&input.clone(), "[^a-zA-Z0-9]", "_", true, __sh_match_class_ch);
    uppercase = sanitized.clone().to_uppercase();
    println!("Input: '{}' -> Sanitized: '{}' -> Uppercase: '{}'", input, sanitized, uppercase);
    { let __sh_buf = std::path::Path::new(&__sh_arg(0)).is_file() && {
print!("File exists\n");
(0) == 0
};  if !__sh_buf {
        print!("File not found\n");
    }
    }
    { let __sh_buf = (std::path::Path::new(&__sh_arg(1)).is_dir() && { let __sh_res = std::env::set_current_dir(__sh_arg(1)); __sh_res.is_ok() }) && {
println!("{}", std::env::current_dir().map(|p| p.display().to_string()).unwrap_or_default());
(0) == 0
};  if !__sh_buf {
        print!("Directory not accessible\n");
    }
    }
    print!("Script completed successfully!\n");
    let __sh_final = (0);
    {let hs = std::mem::take(&mut *__SH_TRAPS.lock().unwrap()); for h in hs { let _ = __sh_spawn(&h, None); }};
    std::process::ExitCode::from(__sh_final as u8)
}
