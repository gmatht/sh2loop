#![allow(non_upper_case_globals)]
use std::sync::Mutex;
use std::cell::RefCell;

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

thread_local! {
static __SHV_d: RefCell<String> = const { RefCell::new(String::new()) };
}

fn __sh_exec_child(mut c: std::process::Command, input: Option<&[u8]>) -> (Vec<u8>, i32) {
    use std::io::Write;
    use std::process::Stdio;
    if __SH_OUT.lock().unwrap().is_some() { c.stdout(Stdio::piped()); } else { let _ = std::io::stdout().flush(); }
    if input.is_some() { c.stdin(Stdio::piped()); }
    let Ok(mut ch) = c.spawn() else { return (Vec::new(), 1) };
    if let (Some(d), Some(mut si)) = (input, ch.stdin.take()) { let _ = si.write_all(d); }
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

fn __sh_mktemp() -> String {
    let t = format!("{}/tmp.XXXXXX", std::env::temp_dir().display());
    let b = t.trim_end_matches('X'); let n = t.len() - b.len();
    for i in 0..100000u64 { let s = format!("{}{:0w$x}", b, (std::process::id() as u64 + i * 0x9E37) & ((1u64 << (4 * n.min(16))) - 1), w = n);
        if (std::fs::create_dir(&s)).is_ok() { return s; } }
    String::new()
}

fn __sh_sink(b: &[u8]) {
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

fn __sh_lines_of(s: &str) -> Vec<String> {
    if s.is_empty() { return Vec::new(); }
    let mut v: Vec<String> = s.split('\n').map(str::to_string).collect();
    if s.ends_with('\n') { v.pop(); }
    v
}

fn __sh_firstn(s: &str, n: i64, from_end: bool) -> String {
    if n <= 0 { return String::new(); }
    let ls: Vec<&str> = s.split('\n').collect();
    if from_end { ls[ls.len().saturating_sub(n as usize)..].join("\n") } else { ls[..(n as usize).min(ls.len())].join("\n") }
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    let cut_result: String;
    let head_result: String;
    let line_count: String;
    let tail_result: String;
    let tr_result: String;
    let word_count: String;
    print!("=== Text Processing Commands ===\n");
    let file_content = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf0: Vec<u8> = Vec::new();
    let _ = __sh_spawn(&format!("{}|{}", "'cat' '000__04c_text_processing_commands.sh'", "'head' '-5'"),Some(&__sh_pbuf0)); 
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    print!("First 5 lines of this file:\n");
    println!("{}", file_content);
    let grep_result = __sh_capture_rc_argv(&["grep", "-n", "echo", "000__04c_text_processing_commands.sh"]);
    print!("Lines containing 'echo':\n");
    println!("{}", grep_result);
    let sed_result = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf1: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("Hello World\n".as_bytes());
    __sh_pbuf1 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    let _ = {let mut c = std::process::Command::new((&["sed", "s/World/Universe/"])[0]);
    c.args(&(&["sed", "s/World/Universe/"])[1..]);
    let (out, rc) = __sh_exec_child(c, Some(&__sh_pbuf1));
    __sh_sink(&out);
    rc}; 
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("Sed result: {}", sed_result);
    let awk_result = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf3: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("1 2 3 4 5\n".as_bytes());
    __sh_pbuf3 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    let _ = __sh_spawn("'awk' '{print $1 + $2}'",Some(&__sh_pbuf3)); 
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("Awk sum result: {}", awk_result);
    let sort_result = { let mut __sh_lines: Vec<String> = __sh_lines_of(&("zebra\napple\nbanana".to_string())); __sh_lines.sort();  __sh_lines.join("\n") };
    print!("Sorted words:\n");
    println!("{}", sort_result);
    let uniq_result = { let mut __sh_lines: Vec<String> = __sh_lines_of(&("apple\napple\nbanana\nbanana\ncherry".to_string())); __sh_lines.dedup(); __sh_lines.join("\n") };
    print!("Unique words:\n");
    println!("{}", uniq_result);
    word_count = ("Hello World".to_string().split_whitespace().count() as i64).to_string();
    line_count = ("line1\nline2\nline3\n".to_string().matches('\n').count() as i64).to_string();
    println!("Word count: {}", word_count);
    println!("Line count: {}", line_count);
    head_result = __sh_firstn(&("1\n2\n3\n4\n5\n6\n7\n8\n9\n10".to_string()), 3, false);
    println!("First 3 numbers: {}", head_result);
    tail_result = __sh_firstn(&("1\n2\n3\n4\n5\n6\n7\n8\n9\n10".to_string()), 3, true);
    println!("Last 3 numbers: {}", tail_result);
    cut_result = { let __sh_s: String = "apple:banana:cherry".to_string(); let __sh_d: &str = ":"; if !__sh_s.contains(__sh_d) { if false { String::new() } else { __sh_s } } else { __sh_s.split(__sh_d).enumerate() .filter(|(i, _)| [1].contains(i)) .map(|(_, f)| f).collect::<Vec<&str>>().join(":") } };
    println!("Second field: {}", cut_result);
    let _ = std::fs::write("temp1.txt", "1\n2\n3\n");
    let _ = std::fs::write("temp2.txt", "a\nb\nc\n");
    let paste_result = __sh_capture_rc_argv(&["paste", "temp1.txt", "temp2.txt"]);
    print!("Pasted columns:\n");
    println!("{}", paste_result);
    {
        let mut __sh_status: i32 = 0;
        let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
            std::io::ErrorKind::NotFound => "No such file or directory".into(),
            std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
            std::io::ErrorKind::AlreadyExists => "File exists".into(),
            std::io::ErrorKind::IsADirectory => "Is a directory".into(),
            std::io::ErrorKind::NotADirectory => "Not a directory".into(),
            _ => __e.to_string() } };
        for __sh_path in &vec!["temp1.txt".to_string(), "temp2.txt".to_string()] {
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
    let _ = std::fs::write("file1.txt", "apple\nbanana\ncherry\n");
    let _ = std::fs::write("file2.txt", "banana\ncherry\ndate\n");
    let comm_result = __sh_capture_rc_argv(&["comm", "-12", "file1.txt", "file2.txt"]);
    print!("Common lines:\n");
    println!("{}", comm_result);
    let diff_result = __sh_capture_rc_argv(&["diff", "file1.txt", "file2.txt"]);
    print!("File differences:\n");
    println!("{}", diff_result);
    shv!(__SHV_d, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp(); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    { let __sh_buf = { let __sh_res = std::env::set_current_dir(shv!(__SHV_d, |v| v.borrow().clone())); __sh_res.is_ok() };  if !__sh_buf {
        {}
        std::process::exit(1);
    }
    }
    tr_result = "HELLO WORLD".to_string().chars().map(|__sh_ch| match "ABCDEFGHIJKLMNOPQRSTUVWXYZ".chars().position(|__sh_from_ch| __sh_from_ch == __sh_ch) { Some(i) => "abcdefghijklmnopqrstuvwxyz".chars().nth(i.min(25)).unwrap_or(__sh_ch), None => __sh_ch }).collect::<String>();
    println!("Lowercase: {}", tr_result);
    let xargs_result = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf5: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("1 2 3\n".as_bytes());
    __sh_pbuf5 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    let _ = __sh_spawn("'xargs' '-n' '1' 'echo' 'Number:'",Some(&__sh_pbuf5)); 
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    print!("Xargs result:\n");
    println!("{}", xargs_result);
    {
        let mut __sh_status: i32 = 0;
        let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
            std::io::ErrorKind::NotFound => "No such file or directory".into(),
            std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
            std::io::ErrorKind::AlreadyExists => "File exists".into(),
            std::io::ErrorKind::IsADirectory => "Is a directory".into(),
            std::io::ErrorKind::NotADirectory => "Not a directory".into(),
            _ => __e.to_string() } };
        for __sh_path in &vec!["file1.txt".to_string(), "file2.txt".to_string()] {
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
    { let __sh_res = std::env::set_current_dir("/"); let _ = if __sh_res.is_ok() { 0 } else { 1 }; };
    {
        let mut __sh_status: i32 = 0;
        let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
            std::io::ErrorKind::NotFound => "No such file or directory".into(),
            std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
            std::io::ErrorKind::AlreadyExists => "File exists".into(),
            std::io::ErrorKind::IsADirectory => "Is a directory".into(),
            std::io::ErrorKind::NotADirectory => "Not a directory".into(),
            _ => __e.to_string() } };
        for __sh_path in &vec![shv!(__SHV_d, |v| v.borrow().clone())] {
            match std::fs::symlink_metadata(__sh_path) {
                Ok(__sh_mapped) => {
            let __sh_res = if __sh_mapped.is_dir() {
                std::fs::remove_dir_all(__sh_path)
            } else {
                std::fs::remove_file(__sh_path)
            };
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
    print!("=== Text Processing Commands Complete ===\n");
    std::process::ExitCode::SUCCESS
}
