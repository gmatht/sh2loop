#![allow(non_upper_case_globals)]
use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};
use std::cell::{Cell, RefCell};
use std::collections::BTreeMap;


static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);
static __SH_STDIN: Mutex<Option<Box<dyn std::io::Read + Send>>> = Mutex::new(None);
static __SH_STDIN_PATH: Mutex<Option<std::path::PathBuf>> = Mutex::new(None);
static __SH_BG: Mutex<Vec<(u32, std::process::Child)>> = Mutex::new(Vec::new());
static __SH_BGTHREADS: Mutex<Vec<std::thread::JoinHandle<()>>> = Mutex::new(Vec::new());

static __SH_ARITH_ERR: AtomicBool = AtomicBool::new(false);
static __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);
static __SH_RET: Mutex<String> = Mutex::new(String::new());

thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
static __SH_OUTFILE_TL: RefCell<Option<std::fs::File>> = const { RefCell::new(None) };
static __SHV___ps_tmp0: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV___ps_tmp1: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV___ps_tmp2: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV___sh2_casesubj_0_: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV___sh2_casesubj_1_: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV___sh2_casesubj_2_: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV___sh2_tc0_: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_a: Cell<i64> = const { Cell::new(0) };
static __SHV_args: RefCell<Vec<String>> = const { RefCell::new(Vec::new()) };
static __SHV_array: RefCell<Vec<String>> = const { RefCell::new(Vec::new()) };
static __SHV_b: Cell<i64> = const { Cell::new(0) };
static __SHV_c: Cell<i64> = const { Cell::new(0) };
static __SHV_counter: Cell<i64> = const { Cell::new(0) };
static __SHV_d: Cell<i64> = const { Cell::new(0) };
static __SHV_e: Cell<i64> = const { Cell::new(0) };
static __SHV_f: Cell<i64> = const { Cell::new(0) };
static __SHV_flags: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_g: Cell<i64> = const { Cell::new(0) };
static __SHV_h: Cell<i64> = const { Cell::new(0) };
static __SHV_i: Cell<i64> = const { Cell::new(0) };
static __SHV_index: Cell<i64> = const { Cell::new(0) };
static __SHV_j: Cell<i64> = const { Cell::new(0) };
static __SHV_k: Cell<i64> = const { Cell::new(0) };
static __SHV_key: Cell<i64> = const { Cell::new(0) };
static __SHV_l: Cell<i64> = const { Cell::new(0) };
static __SHV_line: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_m: Cell<i64> = const { Cell::new(0) };
static __SHV_matrix: RefCell<BTreeMap<String, String>> = const { RefCell::new(BTreeMap::new()) };
static __SHV_n: Cell<i64> = const { Cell::new(0) };
static __SHV_options: RefCell<BTreeMap<String, String>> = const { RefCell::new(BTreeMap::new()) };
static __SHV_output: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_result: RefCell<Vec<String>> = const { RefCell::new(Vec::new()) };
static __SHV_value: Cell<i64> = const { Cell::new(0) };
static __SHV_x: Cell<i64> = const { Cell::new(0) };
static __SHV_y: Cell<i64> = const { Cell::new(0) };
static __SHV_z: Cell<i64> = const { Cell::new(0) };
}

fn __sh_q(s: &str) -> String { format!("'{}'", s.replace('\'', "'\\''")) }

fn __sh_wq(ws: &[&str]) -> String {
    ws.iter().map(|w| __sh_q(w)).collect::<Vec<_>>().join(" ")
}

fn __sh_pow(a: i64, b: i64) -> i64 {
    if b < 0 { eprintln!("sh2: {} ** {}: exponent less than 0", a, b); std::process::exit(1); }
    a.wrapping_pow(b.clamp(0, u32::MAX as i64) as u32)
}

fn __sh_print_words(ws: &[Vec<String>], nl: bool) {
    if __SH_ARITH_WORD_FAIL.swap(false, Ordering::Relaxed) { return; }
    let mut s = ws.iter().flatten().map(String::as_str).collect::<Vec<_>>().join(" ");
    if nl { s.push('\n'); }
    __sh_sink(s.as_bytes());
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

fn __sh_spawn_argv(argv: &[&str], input: Option<&[u8]>) -> i32 {
    if argv.is_empty() { return 0; }
    let mut c = std::process::Command::new(argv[0]);
    c.args(&argv[1..]);
    let (out, rc) = __sh_exec_child(c, input);
    __sh_sink(&out);
    rc
}

fn __sh_match_esc(pat: &str, s: &str) -> bool {
    let pat = pat.split('\0').next().unwrap_or(pat);
    let p: Vec<char> = pat.chars().collect();
    fn one(p: &[char], pi: usize, c: char) -> Option<usize> {
        match *p.get(pi)? {
            '*' => None,
            '?' => Some(pi + 1),
            '\\' => if pi + 1 < p.len() && p[pi + 1] == c { Some(pi + 2) } else { None },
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

fn __sh_substr(s: &str, off: i64, len: i64) -> String {
    let n = s.chars().count() as i64;
    let o = (if off < 0 { n + off } else { off }).clamp(0, n);
    let l = if len < 0 { (n + len).saturating_sub(o) } else { len };
    s.chars().skip(o as usize).take(l.clamp(0, n - o) as usize).collect()
}

fn __sh_regex(text: &str, pat: &str, flags: &str) -> Option<bool> {
    let pat = if flags.contains('i') { format!("(?i){pat}") } else { pat.to_string() };
    match regex::Regex::new(&pat) {
        Ok(re) => Some(re.is_match(text)),
        Err(_) => None,
    }
}

fn __sh_div(a: i64, b: i64) -> i64 {
    if b == 0 { __SH_ARITH_ERR.store(true, Ordering::Relaxed); 0 } else { a / b }
}

fn __sh_mod(a: i64, b: i64) -> i64 {
    if b == 0 { __SH_ARITH_ERR.store(true, Ordering::Relaxed); 0 } else { a % b }
}

fn __sh_ret_rc(v: &str) -> i32 {
    match v.trim().parse::<i64>() { Ok(n) => (n & 0xff) as i32, Err(_) => 255 }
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

fn __sh_lines_of(s: &str) -> Vec<String> {
    if s.is_empty() { return Vec::new(); }
    let mut v: Vec<String> = s.split('\n').map(str::to_string).collect();
    if s.ends_with('\n') { v.pop(); }
    v
}

fn __sh_trmap(s: &str, from: &str, to: &str) -> String {
    let f: Vec<char> = from.chars().collect();
    let t: Vec<char> = to.chars().collect();
    s.chars().map(|c| match f.iter().position(|&x| x == c) {
        Some(i) => t[i.min(t.len() - 1)],
        None => c,
    }).collect()
}

fn __sh_regex_rc(t: &str, p: &str, f: &str) -> bool {
    match __sh_regex(t, p, f) {
        Some(m) => m,
        None => { __SH_RC.set(2); false }
    }
}

fn __sh_aindex_slice(v: &[String], k: i64) -> String {
    let n = v.len() as i64;
    let p = if k < 0 { n + k } else { k };
    if p >= 0 && p < n { v[p as usize].clone() } else { String::new() }
}

fn __sh_num_of(s: &str) -> i64 {
    s.trim().parse::<i64>().unwrap_or(0)
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    shv!(__SHV_result, |v| *v.borrow_mut() = vec![{ let __sh_value = ((((__sh_div((shv!(__SHV_a, |v| v.get()) + shv!(__SHV_b, |v| v.get())) * (shv!(__SHV_c, |v| v.get()) - shv!(__SHV_d, |v| v.get())),__sh_mod(shv!(__SHV_e, |v| v.get()),shv!(__SHV_f, |v| v.get()))) + __sh_pow(shv!(__SHV_g, |v| v.get()),shv!(__SHV_h, |v| v.get()))) - (shv!(__SHV_i, |v| v.get()) << shv!(__SHV_j, |v| v.get()))) | ((shv!(__SHV_k, |v| v.get()) & shv!(__SHV_l, |v| v.get())) ^ (shv!(__SHV_m, |v| v.get()) | shv!(__SHV_n, |v| v.get()))))).to_string(); let __sh_failed = __SH_ARITH_ERR.swap(false, Ordering::Relaxed); let _ = if __sh_failed { 1 } else { 0 }; if __sh_failed { String::new() } else { __sh_value } }]);
    shv!(__SHV_matrix, |v| { v.borrow_mut().insert("0,0".to_string(), { let __sh_value = (((shv!(__SHV_x, |v| v.get()) + shv!(__SHV_y, |v| v.get())) * shv!(__SHV_z, |v| v.get()))).to_string(); let __sh_failed = __SH_ARITH_ERR.swap(false, Ordering::Relaxed); let _ = if __sh_failed { 1 } else { 0 }; if __sh_failed { String::new() } else { __sh_value } }); });
    shv!(__SHV_matrix, |v| { v.borrow_mut().insert("1,1".to_string(), shv!(__SHV_array, |v| v.borrow().get(shv!(__SHV_index, |v| v.get()) as usize).cloned().unwrap_or_default())); });
    shv!(__SHV_matrix, |v| { v.borrow_mut().insert("2,2".to_string(), String::new()); });
    shv!(__SHV_matrix, |v| { v.borrow_mut().insert("3,3".to_string(), shv!(__SHV_array, |v| v.borrow().len().to_string())); });
    shv!(__SHV_output, |v| *v.borrow_mut() = {
    let __cap_oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let __cap_oldin = __SH_STDIN.lock().unwrap().take();
    __sh_print_words(&[vec![format!("Result: {}", {
    let __cap_oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let __cap_oldin = __SH_STDIN.lock().unwrap().take();
    __sh_print_words(&[vec![format!("Nested: {}", {
    let __cap_oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let __cap_oldin = __SH_STDIN.lock().unwrap().take();
    __sh_print_words(&[vec![format!("Deep: {}", {
    let __cap_oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let __cap_oldin = __SH_STDIN.lock().unwrap().take();
    __sh_sink("Level 4\n".as_bytes());
    *__SH_STDIN.lock().unwrap() = __cap_oldin;
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __cap_oldout);
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
})]], true);
    *__SH_STDIN.lock().unwrap() = __cap_oldin;
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __cap_oldout);
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
})]], true);
    *__SH_STDIN.lock().unwrap() = __cap_oldin;
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __cap_oldout);
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
})]], true);
    *__SH_STDIN.lock().unwrap() = __cap_oldin;
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __cap_oldout);
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
});
    println!("{}", { let __sh_value = std::env::var("var").unwrap_or_default(); if __sh_value.is_empty() { format!("{}", { let __sh_value = std::env::var("default").unwrap_or_default(); if __sh_value.is_empty() { format!("{}", { let __sh_value = std::env::var("fallback").unwrap_or_default(); if __sh_value.is_empty() { "computed".to_string() } else { __sh_value.to_string() } }) } else { __sh_value.to_string() } }) } else { __sh_value.to_string() } });
    println!("{}", { let __sh_k = shv!(__SHV_index, |v| v.get()); shv!(__SHV_array, |v| __sh_aindex_slice(&v.borrow(), __sh_k)) });
    println!("{}", std::env::var("!prefix*").unwrap_or_default().chars().skip((0) as usize).take((3) as usize).collect::<String>());
    let mut __sh_pbuf10: Vec<u8> = Vec::new();
    {
    let __sh_oldout11 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    { let __sh_c = "# This is a comment\n$(echo \"Command substitution\")\n${var:-default}\n$(( 1 + 2 * 3 ))\n".to_string(); __sh_sink(__sh_c.as_bytes()); }
    __sh_pbuf10 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout11);
}
    let _ = __sh_spawn(&format!("{}|{}", "'grep' '-v' '^#'", "'sed' 's/^/  /'"),Some(&__sh_pbuf10)); 
    let __sh_bgthread = std::thread::spawn(move || {
    std::thread::sleep(std::time::Duration::from_secs_f64(("1").trim().parse::<f64>().unwrap_or(0.0).max(0.0)));
    print!("Starting\n");
});
__SH_BGTHREADS.lock().unwrap().push(__sh_bgthread);
    let __sh_bgthread = std::thread::spawn(move || {
    std::thread::sleep(std::time::Duration::from_secs_f64(("2").trim().parse::<f64>().unwrap_or(0.0).max(0.0)));
    print!("Processing\n");
});
__SH_BGTHREADS.lock().unwrap().push(__sh_bgthread);
    { for (_, mut h) in std::mem::take(&mut *__SH_BG.lock().unwrap()) { let _ = h.wait(); }
    for th in std::mem::take(&mut *__SH_BGTHREADS.lock().unwrap()) { let _ = th.join(); } }
    print!("All done\n");
    if (__sh_regex_rc(&std::env::var("var").unwrap_or_default().to_string(), "^[0-9]+$", "") && __sh_num_of(&std::env::var("var").unwrap_or_default()) > 0) && std::path::Path::new(&std::env::var("file").unwrap_or_default()).is_file() {
        if __sh_regex_rc(&std::env::var("array[@]").unwrap_or_default().to_string(), "value", "") || shv!(__SHV_array, |v| v.borrow().len() as i64) > 5 {
            if !__sh_capture_rc(&"echo \"$var\" | grep -q \"pattern\"").is_empty() {
                print!("Deeply nested condition met\n");
            }
        }
    }
    shv!(__SHV___sh2_casesubj_1_, |v| *v.borrow_mut() = format!("{}", __sh_trmap(&(std::env::var("var").unwrap_or_default()), "ABCDEFGHIJKLMNOPQRSTUVWXYZ", "abcdefghijklmnopqrstuvwxyz")));
    if __sh_match_esc("*[0-9]*", &shv!(__SHV___sh2_casesubj_1_, |v| v.borrow().clone())) {
        shv!(__SHV___sh2_casesubj_0_, |v| *v.borrow_mut() = format!("{}", std::env::var("var").unwrap_or_default().to_lowercase()));
        if shv!(__SHV___sh2_casesubj_0_, |v| v.borrow().clone()).contains("pattern") {
            print!("Double nested pattern\n");
        } else {
            print!("Single nested pattern\n");
        }
    } else {
        print!("No numbers\n");
    }
    let __sh_arith_value12 = { let __sh_value = 0; shv!(__SHV_i, |v| v.set(__sh_value)); __sh_value };
    let __sh_num13 = if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { 0 } else { __sh_arith_value12 };
    let _ = if __sh_num13 != 0 { 0 } else { 1 }; 
    let mut __sh_while_ran14 = false;
    let mut __sh_while_last15 = 0;
    while shv!(__SHV_i, |v| v.get()) < shv!(__SHV_array, |v| v.borrow().len() as i64) {
        __sh_while_ran14 = true;
        let __sh_arith_value16 = { let __sh_value = 0; shv!(__SHV_j, |v| v.set(__sh_value)); __sh_value };
        let __sh_num17 = if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { 0 } else { __sh_arith_value16 };
        __SH_RC.set(if __sh_num17 != 0 { 0 } else { 1 });
        while shv!(__SHV_j, |v| v.get()) < std::env::var("array[i]").unwrap_or_default().chars().count() as i64 {
            if __sh_num_of(&(shv!(__SHV_array, |v| v.borrow().get(shv!(__SHV_i, |v| v.get()) as usize).cloned().unwrap_or_default()))) > __sh_num_of(&std::env::var("threshold").unwrap_or_default()) {
                { let __sh_piece = (__sh_num_of(&(shv!(__SHV_result, |v| v.borrow().get(shv!(__SHV_i, |v| v.get()) as usize).cloned().unwrap_or_default()))) + __sh_num_of(&(shv!(__SHV_array, |v| v.borrow().get(shv!(__SHV_i, |v| v.get()) as usize).cloned().unwrap_or_default())))).to_string(); shv!(__SHV_result, |v| { let mut b = v.borrow_mut(); let i = shv!(__SHV_i, |v| v.get()) as usize; if b.len() <= i { b.resize(i + 1, String::new()); } b[i] = __sh_piece; }); }
            }
            let __sh_arith_value20 = { let __sh_out = shv!(__SHV_j, |v| v.get()); shv!(__SHV_j, |v| v.set(shv!(__SHV_j, |v| v.get()) +1)); __sh_out };
            let __sh_num21 = if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { 0 } else { __sh_arith_value20 };
            __SH_RC.set(if __sh_num21 != 0 { 0 } else { 1 });
        }
        let __sh_arith_value22 = { let __sh_out = shv!(__SHV_i, |v| v.get()); shv!(__SHV_i, |v| v.set(shv!(__SHV_i, |v| v.get()) +1)); __sh_out };
        let __sh_num23 = if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { 0 } else { __sh_arith_value22 };
        __sh_while_last15 = (if __sh_num23 != 0 { 0 } else { 1 });
    }
    if !__sh_while_ran14 { __SH_RC.set(0); } else { __SH_RC.set(__sh_while_last15); }
    shv!(__SHV___ps_tmp0, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    {
        let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create(&shv!(__SHV___ps_tmp0, |v| v.borrow().clone())).unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
        let __sh_pbuf24: Vec<u8> = Vec::new();
        let _ = __sh_spawn(&format!("{}|{}", __sh_wq(&["grep", "-v", "^#", &*(std::env::var("input_file").unwrap_or_default())]), __sh_wq(&["head", "-n", &*(std::env::var("max_lines").unwrap_or_default())])),Some(&__sh_pbuf24)); 
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
    }
    {
        let __oldin = __SH_STDIN.lock().unwrap().take();
        let __oldinp = __SH_STDIN_PATH.lock().unwrap().take();
        *__SH_STDIN.lock().unwrap() = Some(Box::new(std::fs::File::open(&shv!(__SHV___ps_tmp0, |v| v.borrow().clone())).unwrap_or_else(|_| { let f = std::fs::File::open("/dev/null").unwrap(); f })));
        *__SH_STDIN_PATH.lock().unwrap() = Some(std::path::PathBuf::from(&shv!(__SHV___ps_tmp0, |v| v.borrow().clone())));
        while {
__SH_RC.set(0);
{ let __sh_buf = {
let (__sh_line, __sh_gotline) = {let mut br = std::io::BufReader::new(match __SH_STDIN.lock().unwrap().take() { Some(r) => r, None => Box::new(std::io::stdin()) });
let mut b: Vec<u8> = Vec::new();
use std::io::BufRead;
let n = br.read_until(b'\n', &mut b).unwrap_or(0);
*__SH_STDIN.lock().unwrap() = Some(Box::new(std::io::Cursor::new(br.buffer().to_vec())));
if b.last() == Some(&b'\n') { b.pop();
} (String::from_utf8_lossy(&b).to_string(), n > 0)};
let __sh_field: Vec<String> = vec![__sh_line.clone()];
shv!(__SHV_line, |v| *v.borrow_mut() = __sh_field.get(0).cloned().unwrap_or_default());
__SH_RC.set(if __sh_gotline { 0 } else { 1 });
__sh_gotline
} && !shv!(__SHV_line, |v| v.borrow().clone()).is_empty(); __SH_RC.set(if __sh_buf { 0 } else { 1 }); if __sh_buf {
    { let __sh_value = (shv!(__SHV_counter, |v| v.get()) < __sh_num_of(&std::env::var("max_lines").unwrap_or_default())) as i64; __SH_RC.set(if __sh_value != 0 { 0 } else { 1 }); __sh_value };
}
}
__SH_RC.get() == 0
} {
            if __sh_regex_rc(&shv!(__SHV_line, |v| v.borrow().clone()).to_string(), "^[[:space:]]*#", "") {
                continue;
            }
            if __sh_match_esc("*\\$\\(*\\)*", &shv!(__SHV_line, |v| v.borrow().clone())) {
                println!("Contains command substitution: {}", shv!(__SHV_line, |v| v.borrow().clone()));
            } else if __sh_match_esc("*\\$\\{[^}]*\\}*", &shv!(__SHV_line, |v| v.borrow().clone())) {
                println!("Contains parameter expansion: {}", shv!(__SHV_line, |v| v.borrow().clone()));
            } else if __sh_match_esc("*\\$\\(\\(*\\)\\)*", &shv!(__SHV_line, |v| v.borrow().clone())) {
                println!("Contains arithmetic expansion: {}", shv!(__SHV_line, |v| v.borrow().clone()));
            }
            let __sh_arith_value27 = { let __sh_out = shv!(__SHV_counter, |v| v.get()); shv!(__SHV_counter, |v| v.set(shv!(__SHV_counter, |v| v.get()) +1)); __sh_out };
            let __sh_num28 = if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { 0 } else { __sh_arith_value27 };
            __SH_RC.set(if __sh_num28 != 0 { 0 } else { 1 });
        }
        *__SH_STDIN.lock().unwrap() = __oldin;
        *__SH_STDIN_PATH.lock().unwrap() = __oldinp;
    }
    let __ps_saved_rc = __SH_RC.get();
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
    { let __sh_piece = format!("{}", (__sh_num_of(&std::env::var("var").unwrap_or_default()) + __sh_num_of(&(shv!(__SHV_array, |v| v.borrow().get(shv!(__SHV_index, |v| v.get()) as usize).cloned().unwrap_or_default())))).to_string()); shv!(__SHV_result, |v| { let mut b = v.borrow_mut(); let i = 0 as usize; if b.len() <= i { b.resize(i + 1, String::new()); } b[i] = __sh_piece; }); }
    let mut __sh_pbuf29: Vec<u8> = Vec::new();
    {
    let __sh_oldout30 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf31: Vec<u8> = Vec::new();
    {
    let __sh_oldout32 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf33: Vec<u8> = Vec::new();
    {
    let __sh_oldout34 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("Level 3\n".as_bytes());
    __sh_sink("Level 4\n".as_bytes());
    __sh_sink("Still level 4\n".as_bytes());
    __sh_pbuf33 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout34);
}
    let _ = __sh_spawn_argv(&["grep","Level"],Some(&__sh_pbuf33)); 
    __sh_pbuf31 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout32);
}
    let _ = __sh_spawn_argv(&["sed", "s/Level/Depth/"],Some(&__sh_pbuf31)); 
    __sh_pbuf29 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout30);
}
    let _ = __sh_spawn_argv(&["wc", "-l"],Some(&__sh_pbuf29)); 
    shv!(__SHV___ps_tmp1, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    {
        let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create(&shv!(__SHV___ps_tmp1, |v| v.borrow().clone())).unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
        __sh_print_words(&[vec![{ let mut __sh_lines: Vec<String> = __sh_lines_of(&(std::fs::read_to_string("file1.txt").unwrap_or_default())); __sh_lines.sort();  __sh_lines.join("\n") }]], false);
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
    }
    shv!(__SHV___ps_tmp2, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    {
        let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create(&shv!(__SHV___ps_tmp2, |v| v.borrow().clone())).unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
        __sh_print_words(&[vec![{ let mut __sh_lines: Vec<String> = __sh_lines_of(&(std::fs::read_to_string("file2.txt").unwrap_or_default())); __sh_lines.sort();  __sh_lines.join("\n") }]], false);
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
    }
    let __ps_saved_rc = (__sh_spawn(&format!("{} 2>&{}", format!("{} > {}", __sh_wq(&["diff", &*(shv!(__SHV___ps_tmp1, |v| v.borrow().clone())), &*(shv!(__SHV___ps_tmp2, |v| v.borrow().clone()))]), __sh_q("comparison.txt")), 1),None));
    {
        let mut __sh_status: i32 = 0;
        let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
            std::io::ErrorKind::NotFound => "No such file or directory".into(),
            std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
            std::io::ErrorKind::AlreadyExists => "File exists".into(),
            std::io::ErrorKind::IsADirectory => "Is a directory".into(),
            std::io::ErrorKind::NotADirectory => "Not a directory".into(),
            _ => __e.to_string() } };
        for __sh_path in &vec![shv!(__SHV___ps_tmp1, |v| v.borrow().clone()), shv!(__SHV___ps_tmp2, |v| v.borrow().clone())] {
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
    if ((!std::env::var("var").unwrap_or_default().is_empty()) && std::path::Path::new(&std::env::var("file").unwrap_or_default()).is_file()) || std::path::Path::new(&std::env::var("dir").unwrap_or_default()).is_dir() && __sh_num_of(&__sh_capture_rc(&"wc -l < \"$file\"")) > 10 {
        print!("Complex test passed\n");
    }
    print!("a1x a1y a1z a2x a2y a2z a3x a3y a3z b1x b1y b1z b2x b2y b2z b3x b3y b3z c1x c1y c1z c2x c2y c2z c3x c3y c3z\n");
    println!("{}", __sh_trmap(&({
    let __cap_oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let __cap_oldin = __SH_STDIN.lock().unwrap().take();
    __sh_print_words(&[vec![format!("UPPER: {}", std::env::var("var").unwrap_or_default().to_uppercase())]], true);
    *__SH_STDIN.lock().unwrap() = __cap_oldin;
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __cap_oldout);
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
}), "ABCDEFGHIJKLMNOPQRSTUVWXYZ", "abcdefghijklmnopqrstuvwxyz"));
    println!("{}", { let __sh_operand: Vec<String> = vec!["--long-option=value with spaces".to_string(), "--array-option".to_string(), "item1".to_string(), "item2".to_string(), "item3".to_string(), "--flag".to_string(), "positional argument".to_string(), { let __sh_value = std::env::var("var").unwrap_or_default(); if __sh_value.is_empty() { "default".to_string() } else { __sh_value.to_string() } }, "computed".to_string()]; complex_function(&__sh_operand) });
    let mut __sh_pbuf35: Vec<u8> = Vec::new();
    {
    let __sh_oldout36 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let __sh_sv37 = shv!(__SHV___sh2_tc0_, |v| v.borrow().clone());
    let __sh_sv38 = shv!(__SHV_array, |v| v.borrow().clone());
    let __sh_sv39 = shv!(__SHV_i, |v| v.get());
    let __sh_sv40 = shv!(__SHV_result, |v| v.borrow().clone());
    shv!(__SHV___sh2_tc0_, |v| *v.borrow_mut() = {
    let __cap_oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let __cap_oldin = __SH_STDIN.lock().unwrap().take();
    let mut __sh_pbuf41: Vec<u8> = Vec::new();
    {
    let __sh_oldout42 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_print_words(&[vec![std::env::var("var").unwrap_or_default()]], true);
    __sh_pbuf41 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout42);
}
    let _ = __sh_spawn_argv(&["tr", "[:upper:]", "[:lower:]"],Some(&__sh_pbuf41)); 
    *__SH_STDIN.lock().unwrap() = __cap_oldin;
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __cap_oldout);
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
});
    if __sh_regex_rc(&shv!(__SHV___sh2_tc0_, |v| v.borrow().clone()).to_string(), "^[a-z]+$", "") {
        let __sh_arith_value43 = { let __sh_value = 0; shv!(__SHV_i, |v| v.set(__sh_value)); __sh_value };
        let __sh_num44 = if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { 0 } else { __sh_arith_value43 };
        let _ = if __sh_num44 != 0 { 0 } else { 1 }; 
        let mut __sh_while_ran45 = false;
        let mut __sh_while_last46 = 0;
        while shv!(__SHV_i, |v| v.get()) < shv!(__SHV_array, |v| v.borrow().len() as i64) {
            __sh_while_ran45 = true;
            if __sh_num_of(&(shv!(__SHV_array, |v| v.borrow().get(shv!(__SHV_i, |v| v.get()) as usize).cloned().unwrap_or_default()))) > __sh_num_of(&std::env::var("threshold").unwrap_or_default()) && std::path::Path::new(&std::env::var("files[i]").unwrap_or_default()).is_file() {
                { let __sh_piece = (__sh_num_of(&(shv!(__SHV_result, |v| v.borrow().get(shv!(__SHV_i, |v| v.get()) as usize).cloned().unwrap_or_default()))) + __sh_num_of(&__sh_capture_rc(&"(wc -l < \"${files[i]}\")"))).to_string(); shv!(__SHV_result, |v| { let mut b = v.borrow_mut(); let i = shv!(__SHV_i, |v| v.get()) as usize; if b.len() <= i { b.resize(i + 1, String::new()); } b[i] = __sh_piece; }); }
                __SH_RC.set(0);
            } else {
                __SH_RC.set(0);
            }
            let __sh_arith_value47 = { let __sh_out = shv!(__SHV_i, |v| v.get()); shv!(__SHV_i, |v| v.set(shv!(__SHV_i, |v| v.get()) +1)); __sh_out };
            let __sh_num48 = if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { 0 } else { __sh_arith_value47 };
            __sh_while_last46 = (if __sh_num48 != 0 { 0 } else { 1 });
        }
        if !__sh_while_ran45 { __SH_RC.set(0); } else { __SH_RC.set(__sh_while_last46); }
    } else {
    }
    shv!(__SHV___sh2_tc0_, |v| *v.borrow_mut() = __sh_sv37);
    shv!(__SHV_array, |v| *v.borrow_mut() = __sh_sv38);
    shv!(__SHV_i, |v| v.set(__sh_sv39));
    shv!(__SHV_result, |v| *v.borrow_mut() = __sh_sv40);
    __sh_pbuf35 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout36);
}
    std::process::ExitCode::from((__sh_spawn(&format!("{}|{}", "'sort' '-n'", format!("{} > {}", "'tail' '-n' '5'", __sh_q("final_result.txt"))),Some(&__sh_pbuf35))) as u8)
}

#[allow(dead_code)]
fn complex_function(__argv: &[String]) -> String {
    let __sh_loc_flags: std::cell::RefCell<Option<String>> = std::cell::RefCell::new(None);
    let __sh_loc_i: std::cell::RefCell<Option<i64>> = std::cell::RefCell::new(None);
    let __sh_loc_j: std::cell::RefCell<Option<i64>> = std::cell::RefCell::new(None);
    let __sh_loc_key: std::cell::RefCell<Option<i64>> = std::cell::RefCell::new(None);
    let __sh_loc_value: std::cell::RefCell<Option<i64>> = std::cell::RefCell::new(None);
    shv!(__SHV_args, |v| *v.borrow_mut() = __argv.to_vec());
    { let __words = Vec::<String>::new(); shv!(__SHV_options, |v| { let mut __sh_mapped = v.borrow_mut(); __sh_mapped.clear(); for __sh_word in __words { if let Some(rest) = __sh_word.strip_prefix('[') { if let Some(eq) = rest.find(']') { let __sh_key = rest[..eq].to_string(); let __sh_value = rest[eq + 2..].to_string(); __sh_mapped.insert(__sh_key, __sh_value); } } } }); }
    __SH_RC.set(0);
    if __sh_loc_i.borrow().is_none() { *__sh_loc_i.borrow_mut() = Some(shv!(__SHV_i, |v| v.get())); }
    shv!(__SHV_i, |v| v.set(0));
    __SH_RC.set(0);
    let mut __sh_while_ran49 = false;
    let mut __sh_while_last50 = 0;
    while shv!(__SHV_i, |v| v.get()) < shv!(__SHV_args, |v| v.borrow().len() as i64) {
        __sh_while_ran49 = true;
        shv!(__SHV___sh2_casesubj_2_, |v| *v.borrow_mut() = format!("{}", { let __sh_k = shv!(__SHV_i, |v| v.get()); shv!(__SHV_args, |v| __sh_aindex_slice(&v.borrow(), __sh_k)) }));
        __SH_RC.set(0);
        if shv!(__SHV___sh2_casesubj_2_, |v| v.borrow().clone()).starts_with("--") {
            shv!(__SHV_key, |v| v.set(__sh_num_of(&{ let __sh_str: String = { let __sh_k = shv!(__SHV_i, |v| v.get()); shv!(__SHV_args, |v| __sh_aindex_slice(&v.borrow(), __sh_k)) }.to_string(); if let Some(__sh_res) = __sh_str.strip_prefix("--") { __sh_res.to_string() } else { __sh_str } })));
            shv!(__SHV_value, |v| v.set(__sh_num_of(&{ let __sh_k = shv!(__SHV_i, |v| v.get()) + 1; shv!(__SHV_args, |v| __sh_aindex_slice(&v.borrow(), __sh_k)) })));
            shv!(__SHV_options, |v| { v.borrow_mut().insert(format!("{}", shv!(__SHV_key, |v| v.get()).to_string()), shv!(__SHV_value, |v| v.get()).to_string()); });
            let __sh_arith_value51 = { shv!(__SHV_i, |v| v.set(shv!(__SHV_i, |v| v.get()) + 2)); shv!(__SHV_i, |v| v.get()) };
            let __sh_num52 = if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { 0 } else { __sh_arith_value51 };
            __SH_RC.set(if __sh_num52 != 0 { 0 } else { 1 });
        } else if shv!(__SHV___sh2_casesubj_2_, |v| v.borrow().clone()).starts_with("-") {
            shv!(__SHV_flags, |v| *v.borrow_mut() = { let __sh_str: String = { let __sh_k = shv!(__SHV_i, |v| v.get()); shv!(__SHV_args, |v| __sh_aindex_slice(&v.borrow(), __sh_k)) }.to_string(); if let Some(__sh_res) = __sh_str.strip_prefix("-") { __sh_res.to_string() } else { __sh_str } });
            __SH_RC.set(0);
            if __sh_loc_j.borrow().is_none() { *__sh_loc_j.borrow_mut() = Some(shv!(__SHV_j, |v| v.get())); }
            shv!(__SHV_j, |v| v.set(0));
            __SH_RC.set(0);
            let mut __sh_while_ran53 = false;
            let mut __sh_while_last54 = 0;
            while shv!(__SHV_j, |v| v.get()) < shv!(__SHV_flags, |v| v.borrow().clone()).chars().count() as i64 {
                __sh_while_ran53 = true;
                shv!(__SHV_options, |v| { v.borrow_mut().insert(format!("{}", __sh_substr(&(shv!(__SHV_flags, |v| v.borrow().clone())), shv!(__SHV_j, |v| v.get()), 1)), "true".to_string()); });
                let __sh_arith_value55 = { let __sh_out = shv!(__SHV_j, |v| v.get()); shv!(__SHV_j, |v| v.set(shv!(__SHV_j, |v| v.get()) +1)); __sh_out };
                let __sh_num56 = if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { 0 } else { __sh_arith_value55 };
                __sh_while_last54 = (if __sh_num56 != 0 { 0 } else { 1 });
            }
            if !__sh_while_ran53 { __SH_RC.set(0); } else { __SH_RC.set(__sh_while_last54); }
            let __sh_arith_value57 = { let __sh_out = shv!(__SHV_i, |v| v.get()); shv!(__SHV_i, |v| v.set(shv!(__SHV_i, |v| v.get()) +1)); __sh_out };
            let __sh_num58 = if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { 0 } else { __sh_arith_value57 };
            __SH_RC.set(if __sh_num58 != 0 { 0 } else { 1 });
        } else {
            __sh_while_last50 = (0);
            break;
        }
        __sh_while_last50 = __SH_RC.get();
    }
    if !__sh_while_ran49 { __SH_RC.set(0); } else { __SH_RC.set(__sh_while_last50); }
    let __sh_value = format!("Processed {} options", (shv!(__SHV_options, |v| v.borrow().len() as i64)).to_string()); *__SH_RET.lock().unwrap() = __sh_value.clone(); __SH_RC.set(__sh_ret_rc(&__sh_value));
    if let Some(__sh_loc) = __sh_loc_flags.take() { shv!(__SHV_flags, |v| *v.borrow_mut() = __sh_loc); }
    if let Some(__sh_loc) = __sh_loc_i.take() { shv!(__SHV_i, |v| v.set(__sh_loc)); }
    if let Some(__sh_loc) = __sh_loc_j.take() { shv!(__SHV_j, |v| v.set(__sh_loc)); }
    if let Some(__sh_loc) = __sh_loc_key.take() { shv!(__SHV_key, |v| v.set(__sh_loc)); }
    if let Some(__sh_loc) = __sh_loc_value.take() { shv!(__SHV_value, |v| v.set(__sh_loc)); }
    return __sh_value;
}
