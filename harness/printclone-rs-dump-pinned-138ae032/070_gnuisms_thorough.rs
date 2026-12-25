#![allow(non_upper_case_globals)]
use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};
use std::cell::{Cell, RefCell};
use std::collections::BTreeMap;


static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);
static __SH_STDIN: Mutex<Option<Box<dyn std::io::Read + Send>>> = Mutex::new(None);

static __SH_PIPESTATUS: Mutex<Vec<i32>> = Mutex::new(Vec::new());

static __SH_ARITH_ERR: AtomicBool = AtomicBool::new(false);
static __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);

thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
static __SH_OUTFILE_TL: RefCell<Option<std::fs::File>> = const { RefCell::new(None) };
static __SHV_aa: RefCell<BTreeMap<String, String>> = const { RefCell::new(BTreeMap::new()) };
static __SHV_arr: RefCell<Vec<String>> = const { RefCell::new(Vec::new()) };
static __SHV_k: RefCell<String> = const { RefCell::new(String::new()) };
}

fn __sh_q(s: &str) -> String { format!("'{}'", s.replace('\'', "'\\''")) }

fn __sh_pow(a: i64, b: i64) -> i64 {
    if b < 0 { eprintln!("sh2: {} ** {}: exponent less than 0", a, b); std::process::exit(1); }
    a.wrapping_pow(b.clamp(0, u32::MAX as i64) as u32)
}

fn __sh_atoi(s: &str) -> i64 {
    let t = s.trim();
    if let Some(h) = t.strip_prefix("0x").or_else(|| t.strip_prefix("0X")) {
        return i64::from_str_radix(h, 16).unwrap_or(0);
    }
    t.parse::<i64>().unwrap_or(0)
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
    let mut data = input.map(<[u8]>::to_vec);
    if data.is_none() {
        data = __SH_STDIN.lock().unwrap().take().map(|r| r.bytes().map_while(Result::ok).collect());
    }
    if __SH_OUT.lock().unwrap().is_some() || __SH_OUTFILE_TL.with(|v| v.borrow().is_some()) { c.stdout(Stdio::piped()); } else { let _ = std::io::stdout().flush(); }
    if data.is_some() { c.stdin(Stdio::piped()); }
    let Ok(mut ch) = c.spawn() else { return (Vec::new(), 1) };
    if let (Some(d), Some(mut si)) = (&data, ch.stdin.take()) { let _ = si.write_all(d); }
    ch.wait_with_output().map_or((Vec::new(), 1), |o| (o.stdout, o.status.code().unwrap_or(1)))
}

fn __sh_capture_rc_argv(argv: &[&str]) -> String {
    if argv.is_empty() { String::new()} else {
    let mut c = std::process::Command::new(argv[0]);
    c.args(&argv[1..]);
    c.stdout(std::process::Stdio::piped());
    let (out, _) = __sh_exec_child(c, None);
    String::from_utf8_lossy(&out).trim_end_matches('\n').to_string() }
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

fn __sh_split_words(s: &str) -> Vec<String> {
    s.split(|c: char| c == ' ' || c == '\t' || c == '\n').filter(|w| !w.is_empty()).map(str::to_string).collect()
}

fn __sh_regex(text: &str, pat: &str, flags: &str) -> Option<bool> {
    let pat = if flags.contains('i') { format!("(?i){pat}") } else { pat.to_string() };
    match regex::Regex::new(&pat) {
        Ok(re) => Some(re.is_match(text)),
        Err(_) => None,
    }
}

fn __sh_sink(b: &[u8]) {
    if __SH_OUTFILE_TL.with(|v| v.borrow_mut().as_mut().is_some_and(|f| { let _ = std::io::Write::write_all(f, b); true })) { return; }
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    let mut ly = 0i64;
    let pv: String;
    { let __sh_res = std::env::set_current_dir("/tmp"); let _ = if __sh_res.is_ok() { 0 } else { 1 }; };
    { let __sh_buf = 5 > 3; __SH_RC.set(if __sh_buf { 0 } else { 1 }); __sh_buf };
    println!("arith:  {}", __SH_RC.get());
    { let __sh_buf = "abc" == "abc"; __SH_RC.set(if __sh_buf { 0 } else { 1 }); __sh_buf };
    println!("str:    {}", __SH_RC.get());
    { let __sh_buf = std::path::Path::new("/etc/passwd").is_file(); __SH_RC.set(if __sh_buf { 0 } else { 1 }); __sh_buf };
    println!("file:   {}", __SH_RC.get());
    { let __sh_buf = { let __sh_mapped = __sh_regex("hello world", "^hello", ""); match __sh_mapped { Some(__sh_mapped) => __sh_mapped, None => { __SH_RC.set(2); false } } }; __SH_RC.set(if __sh_buf { 0 } else { 1 }); __sh_buf };
    println!("regex:  {}", __SH_RC.get());
    { let __sh_buf = "".to_string().is_empty(); __SH_RC.set(if __sh_buf { 0 } else { 1 }); __sh_buf };
    println!("empty:  {}", __SH_RC.get());
    { let __sh_buf = !"x".to_string().is_empty(); __SH_RC.set(if __sh_buf { 0 } else { 1 }); __sh_buf };
    println!("nonempty: {}", __SH_RC.get());
    { let __sh_buf = "a".to_string() < "b".to_string(); __SH_RC.set(if __sh_buf { 0 } else { 1 }); __sh_buf };
    println!("lt:     {}", __SH_RC.get());
    { let __sh_buf = "a" != "b"; __SH_RC.set(if __sh_buf { 0 } else { 1 }); __sh_buf };
    println!("ne:    {}", __SH_RC.get());
    { let __sh_buf = !std::path::Path::new("/no/such/file").exists(); __SH_RC.set(if __sh_buf { 0 } else { 1 }); __sh_buf };
    println!("notfile: {}", __SH_RC.get());
    let x = "HeLLo WoRLD".to_string();
    println!("up={}", x.to_uppercase());
    println!("down={}", x.to_lowercase());
    println!("firstup={}", "HeLLo WoRLD");
    let y = "one-two-one".to_string();
    println!("gsub={}", "1-two-1");
    println!("sub={}", "1-two-one");
    println!("prefix={}", "two-one");
    println!("suffix={}", "one-two");
    println!("shortest={}", { let __sh_str: String = y.clone().to_string(); let __sh_delim: &str = "o"; match __sh_str.rfind(__sh_delim) { Some(__sh_begin) => __sh_str[__sh_begin + __sh_delim.len()..].to_string(), None => __sh_str } });
    println!("greedy={}", { let __sh_str: String = y.clone().to_string(); let __sh_delim: &str = "-"; match __sh_str.find(__sh_delim) { Some(__sh_begin) => __sh_str[..__sh_begin].to_string(), None => __sh_str } });
    let z = "0123456789".to_string();
    println!("mid={}", z.chars().skip((2) as usize).take((3) as usize).collect::<String>());
    println!("tail={}", z.chars().skip(5).collect::<String>());
    println!("neg={}", { let __sh_rev: Vec<char> = z.clone().chars().collect(); __sh_rev.iter().rev().take(3).rev().collect::<String>() });
    println!("len={}", (z.clone().len() as i64).to_string());
    shv!(__SHV_arr, |v| *v.borrow_mut() = vec!["alpha".to_string(), "beta".to_string(), "gamma".to_string()]);
    println!("idx={}", { let __sh_idx = 1; let __sh_num = shv!(__SHV_arr, |v| v.borrow().len()) as i64; let __sh_pos = if __sh_idx < 0 { __sh_num + __sh_idx } else { __sh_idx }; if __sh_pos >= 0 && __sh_pos < __sh_num { shv!(__SHV_arr, |v| v.borrow()[__sh_pos as usize].clone()) } else { String::new() } });
    println!("count={}", (shv!(__SHV_arr, |v| v.borrow().len() as i64)).to_string());
    println!("all={}", shv!(__SHV_arr, |v| v.borrow().clone()).join(" "));
    for el in ["alpha", "beta", "gamma"] {
        println!("el={}", el);
    }
    shv!(__SHV_aa, |v| { v.borrow_mut().insert("one".to_string(), "1".to_string()); });
    shv!(__SHV_aa, |v| { v.borrow_mut().insert("two".to_string(), "2".to_string()); });
    shv!(__SHV_aa, |v| { v.borrow_mut().insert("three".to_string(), "3".to_string()); });
    println!("aa-one={}", shv!(__SHV_aa, |v| v.borrow().get("one").cloned().unwrap_or_default()));
    let __sh_items3 = __sh_split_words(&{
    let __cap_oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let __cap_oldin = __SH_STDIN.lock().unwrap().take();
    let mut __sh_pbuf1: Vec<u8> = Vec::new();
    __SH_PIPESTATUS.lock().unwrap().clear();
    {
    let __sh_oldout2 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_print_words(&[shv!(__SHV_aa, |v| v.borrow().keys().cloned().collect::<Vec<String>>())], true);
    __sh_pbuf1 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout2);
    __SH_PIPESTATUS.lock().unwrap().push((0));
}
    __SH_PIPESTATUS.lock().unwrap().push((__sh_spawn(&format!("{}|{}", "'tr' ' ' '\\n'", "'sort'"),Some(&__sh_pbuf1))));
    *__SH_STDIN.lock().unwrap() = __cap_oldin;
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __cap_oldout);
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
});
    let mut __sh_index4: usize = 0;
    loop {
    if !(__sh_index4 < __sh_items3.len()) { break; }
        shv!(__SHV_k, |v| *v.borrow_mut() = __sh_items3[__sh_index4].clone());
        println!("aa[{}]={}", shv!(__SHV_k, |v| v.borrow().clone()), shv!(__SHV_aa, |v| v.borrow().get(&shv!(__SHV_k, |v| v.borrow().clone())).cloned().unwrap_or_default()));
    __sh_index4 += 1;
    }
    { let __sh_c = format!("{}\n", "hello herestring"); __sh_sink(__sh_c.as_bytes()); }
    {
        print!("both\n");
    }
    { { let p = "/tmp/gnu_both.txt".to_string(); match std::fs::read(&p) {
        Ok(d) => __sh_sink(&d),
        Err(e) => {
            let m = match e.kind() {
                std::io::ErrorKind::NotFound => "No such file or directory".into(),
                std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
                std::io::ErrorKind::IsADirectory => "Is a directory".into(),
                _ => e.to_string(),
            };
            eprintln!("cat: {}: {}", p, m);
        }
    } } }
    {
        let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create("/dev/null").unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
        __sh_print_words(&[vec!["err-to-stderr".to_string()]], true);
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
    }
    let mut ax = 8;
    println!("arith={}", ax);
    let __sh_arith_value5 = { let __sh_value = ax * 2; ly = __sh_value; __sh_value };
    let __sh_num6 = if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { 0 } else { __sh_arith_value5 };
    let _ = if __sh_num6 != 0 { 0 } else { 1 }; 
    println!("let={}", ly);
    let __sh_arith_value7 = { let __sh_out = ax; ax = ax +1; __sh_out };
    let __sh_num8 = if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { 0 } else { __sh_arith_value7 };
    let _ = if __sh_num8 != 0 { 0 } else { 1 }; 
    println!("postfix={}", ax);
    println!("pow={}", __sh_pow(2,10));
    let mut __sh_pbuf9: Vec<u8> = Vec::new();
    __SH_PIPESTATUS.lock().unwrap().clear();
    {
    let __sh_oldout10 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_pbuf9 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout10);
    __SH_PIPESTATUS.lock().unwrap().push((1));
}
    {
    let __oldin = __SH_STDIN.lock().unwrap().take();
    *__SH_STDIN.lock().unwrap() = Some(Box::new(std::io::Cursor::new(__sh_pbuf9.clone())));
    *__SH_STDIN.lock().unwrap() = __oldin;
    __SH_PIPESTATUS.lock().unwrap().push((0));
}
    println!("ps={},{}", { let __sh_pipestatus = __SH_PIPESTATUS.lock().unwrap(); __sh_pipestatus.get(0 as usize).cloned().unwrap_or(0).to_string() }, { let __sh_pipestatus = __SH_PIPESTATUS.lock().unwrap(); __sh_pipestatus.get(1 as usize).cloned().unwrap_or(0).to_string() });
    print!("no-nl");
    print!(".\n");
    print!("tab\there\n");
    pv = format!("value-{}", __sh_atoi("42"));
    println!("{}", pv);
    println!("seq: {}", {
    let __cap_oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let __cap_oldin = __SH_STDIN.lock().unwrap().take();
    let mut __sh_pbuf11: Vec<u8> = Vec::new();
    __SH_PIPESTATUS.lock().unwrap().clear();
    __SH_PIPESTATUS.lock().unwrap().push((__sh_spawn(&format!("{}|{}", "'seq' '1' '3'", "'tr' '\\n' ' '"),Some(&__sh_pbuf11))));
    *__SH_STDIN.lock().unwrap() = __cap_oldin;
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __cap_oldout);
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
});
    let _ = __sh_spawn_argv(&["ln", "-s", "-f", "/etc/passwd", "/tmp/gnu_link"],None); 
    println!("readlink-f: {}", __sh_capture_rc_argv(&["readlink", "-f", "/tmp/gnu_link"]));
    println!("readlink-e: {}", __sh_capture_rc_argv(&["readlink", "-e", "/tmp/gnu_link"]));
    println!("readlink-m rc={}", (__sh_spawn(&format!("{} > {}", "'readlink' '-m' '/no/such/path'", __sh_q("/dev/null")),None)));
    let _ = std::fs::write("/tmp/gnu_a.txt", "abc\n");
    let _ = std::fs::write("/tmp/gnu_b.txt", "abd\n");
    println!("cmp-b rc={}", (__sh_spawn_argv(&["cmp", "-b", "/tmp/gnu_a.txt", "/tmp/gnu_b.txt"],None)));
    println!("cmp-n rc={}", (__sh_spawn_argv(&["cmp", "-n", "2", "/tmp/gnu_a.txt", "/tmp/gnu_b.txt"],None)));
    println!("cmp-i rc={}", (__sh_spawn_argv(&["cmp", "-i", "2", "/tmp/gnu_a.txt", "/tmp/gnu_b.txt"],None)));
    let mut __sh_pbuf12: Vec<u8> = Vec::new();
    __SH_PIPESTATUS.lock().unwrap().clear();
    {
    let __sh_oldout13 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_print_words(&[vec!["foo\nbar123\n".to_string()]], false);
    __sh_pbuf12 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout13);
    __SH_PIPESTATUS.lock().unwrap().push((0));
}
    __SH_PIPESTATUS.lock().unwrap().push((__sh_spawn(&format!("{} > {}", "'grep' '-E' '[0-9]+'", __sh_q("/dev/null")),Some(&__sh_pbuf12))));
    println!("grep-P rc={}", __SH_RC.get());
    let mut __sh_pbuf14: Vec<u8> = Vec::new();
    __SH_PIPESTATUS.lock().unwrap().clear();
    {
    let __sh_oldout15 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("a1b2c3\n".as_bytes());
    __sh_pbuf14 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout15);
    __SH_PIPESTATUS.lock().unwrap().push((0));
}
    __SH_PIPESTATUS.lock().unwrap().push((__sh_spawn_argv(&["sed", "-r", "s/[0-9]+/N/g"],Some(&__sh_pbuf14))));
    println!("{}", "AbCdEf".to_string().chars().map(|__sh_ch| match "abcdefghijklmnopqrstuvwxyz".chars().position(|__sh_from_ch| __sh_from_ch == __sh_ch) { Some(i) => "ABCDEFGHIJKLMNOPQRSTUVWXYZ".chars().nth(i.min(25)).unwrap_or(__sh_ch), None => __sh_ch }).collect::<String>());
    println!("{}", { let __sh_mapped: String = "  spaced  ".to_string(); let __sh_squeeze: Vec<char> = " ".chars().collect(); let mut __sh_out = String::new(); for __sh_ch in __sh_mapped.chars() { if __sh_out.chars().last() == Some(__sh_ch) && __sh_squeeze.contains(&__sh_ch) { continue; } __sh_out.push(__sh_ch); } __sh_out });
    let mut __sh_pbuf16: Vec<u8> = Vec::new();
    __SH_PIPESTATUS.lock().unwrap().clear();
    {
    let __sh_oldout17 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_print_words(&[vec!["10K\n2M\n500\n".to_string()]], false);
    __sh_pbuf16 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout17);
    __SH_PIPESTATUS.lock().unwrap().push((0));
}
    __SH_PIPESTATUS.lock().unwrap().push((__sh_spawn_argv(&["sort", "-h"],Some(&__sh_pbuf16))));
    let mut __sh_pbuf18: Vec<u8> = Vec::new();
    __SH_PIPESTATUS.lock().unwrap().clear();
    {
    let __sh_oldout19 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_print_words(&[vec!["short\nvery-long-line-here\n".to_string()]], false);
    __sh_pbuf18 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout19);
    __SH_PIPESTATUS.lock().unwrap().push((0));
}
    __SH_PIPESTATUS.lock().unwrap().push((__sh_spawn_argv(&["wc", "-L"],Some(&__sh_pbuf18))));
    let mut __sh_pbuf20: Vec<u8> = Vec::new();
    __SH_PIPESTATUS.lock().unwrap().clear();
    {
    let __sh_oldout21 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_print_words(&[vec!["abcdef".to_string()]], false);
    __sh_pbuf20 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout21);
    __SH_PIPESTATUS.lock().unwrap().push((0));
}
    __SH_PIPESTATUS.lock().unwrap().push((__sh_spawn_argv(&["head", "-c", "3"],Some(&__sh_pbuf20))));
    println!();
    let mut __sh_pbuf22: Vec<u8> = Vec::new();
    __SH_PIPESTATUS.lock().unwrap().clear();
    {
    let __sh_oldout23 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_print_words(&[vec!["abcdef".to_string()]], false);
    __sh_pbuf22 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout23);
    __SH_PIPESTATUS.lock().unwrap().push((0));
}
    __SH_PIPESTATUS.lock().unwrap().push((__sh_spawn_argv(&["tail", "-c", "2"],Some(&__sh_pbuf22))));
    println!();
    { let __sh_buf = "ABC".to_lowercase() == "abc".to_lowercase(); __SH_RC.set(if __sh_buf { 0 } else { 1 }); if __sh_buf {
        print!("nocase-match\n");
    }
    }
    { let __sh_buf = "ABC" == "abc" && {
print!("case-matters\n");
(0) == 0
}; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if !__sh_buf {
        print!("case-sensitive\n");
    }
    }
    {
        let mut __sh_status: i32 = 0;
        let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
            std::io::ErrorKind::NotFound => "No such file or directory".into(),
            std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
            std::io::ErrorKind::AlreadyExists => "File exists".into(),
            std::io::ErrorKind::IsADirectory => "Is a directory".into(),
            std::io::ErrorKind::NotADirectory => "Not a directory".into(),
            _ => __e.to_string() } };
        for __sh_path in &vec!["/tmp/gnu_both.txt".to_string(), "/tmp/gnu_link".to_string(), "/tmp/gnu_a.txt".to_string(), "/tmp/gnu_b.txt".to_string()] {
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
        __SH_RC.set(__sh_status);
    }
    std::process::ExitCode::from(__SH_RC.get() as u8)
}
