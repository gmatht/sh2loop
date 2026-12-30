#![allow(non_upper_case_globals)]
use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};
use std::cell::{Cell, RefCell};


static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

static __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);

thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
static __SH_OUTFILE_TL: RefCell<Option<std::fs::File>> = const { RefCell::new(None) };
static __SHV_longline: RefCell<String> = const { RefCell::new(String::new()) };
}

fn __sh_q(s: &str) -> String { format!("'{}'", s.replace('\'', "'\\''")) }

fn __sh_print_words(ws: &[Vec<String>], nl: bool) {
    if __SH_ARITH_WORD_FAIL.swap(false, Ordering::Relaxed) { return; }
    let mut s = ws.iter().flatten().map(String::as_str).collect::<Vec<_>>().join(" ");
    if nl { s.push('\n'); }
    __sh_sink(s.as_bytes());
}

fn __sh_exec_child(mut c: std::process::Command, input: Option<&[u8]>) -> (Vec<u8>, i32) {
    use std::io::Write;
    use std::process::Stdio;
    if __SH_OUT.lock().unwrap().is_some() || __SH_OUTFILE_TL.with(|v| v.borrow().is_some()) { c.stdout(Stdio::piped()); } else { let _ = std::io::stdout().flush(); }
    if input.is_some() { c.stdin(Stdio::piped()); }
    let Ok(mut ch) = c.spawn() else { return (Vec::new(), 1) };
    if let (Some(d), Some(mut si)) = (input, ch.stdin.take()) { let _ = si.write_all(d); }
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

fn __sh_sink(b: &[u8]) {
    if __SH_OUTFILE_TL.with(|v| v.borrow_mut().as_mut().is_some_and(|f| { let _ = std::io::Write::write_all(f, b); true })) { return; }
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    print!("== Basic grep parameters ==\n");
    { let __sh_buf = {
let mut __sh_pbuf0: Vec<u8> = Vec::new();
{
    let __sh_oldout1 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("text with pattern\n".as_bytes());
    __sh_pbuf0 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout1);
}
(__sh_spawn_argv(&["grep", "-i", "PATTERN"],Some(&__sh_pbuf0))) == 0
} && {
print!("  -i match: OK\n");
(0) == 0
}; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if !__sh_buf {
        print!("  -i match: FAIL\n");
    }
    }
    let count = {
    let __cap_oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf2: Vec<u8> = Vec::new();
    {
    let __sh_oldout3 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("line1\nline2\nline3\n".as_bytes());
    __sh_pbuf2 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout3);
}
    let _ = __sh_spawn(&format!("{}|{}", "'grep' '-v' 'line2'", "'wc' '-l'"),Some(&__sh_pbuf2)); 
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __cap_oldout);
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("  -v count: {} (expected 2)", count);
    let mut matched = {
    let __cap_oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf4: Vec<u8> = Vec::new();
    {
    let __sh_oldout5 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("match\nno match\nmatch again\n".as_bytes());
    __sh_pbuf4 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout5);
}
    let _ = __sh_spawn_argv(&["grep", "-c", "match"],Some(&__sh_pbuf4)); 
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __cap_oldout);
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("  -c count: {} (expected 2)", matched);
    print!("== Context parameters ==\n");
    let mut __sh_pbuf6: Vec<u8> = Vec::new();
    {
    let __sh_oldout7 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("line1\nline2\nTARGET\nline4\nline5\n".as_bytes());
    __sh_pbuf6 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout7);
}
    let _ = __sh_spawn(&format!("{} > {}", "'grep' '-A' '2' 'TARGET'", __sh_q("/tmp/grep_out.txt")),Some(&__sh_pbuf6)); 
    println!("  -A 2 lines: {} (expected 3)", __sh_capture_rc(&format!("{} < {}", "'wc' '-l'", __sh_q("/tmp/grep_out.txt"))));
    let mut __sh_pbuf8: Vec<u8> = Vec::new();
    {
    let __sh_oldout9 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("line1\nline2\nTARGET\nline4\nline5\n".as_bytes());
    __sh_pbuf8 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout9);
}
    let _ = __sh_spawn(&format!("{} > {}", "'grep' '-B' '2' 'TARGET'", __sh_q("/tmp/grep_out.txt")),Some(&__sh_pbuf8)); 
    println!("  -B 2 lines: {} (expected 3)", __sh_capture_rc(&format!("{} < {}", "'wc' '-l'", __sh_q("/tmp/grep_out.txt"))));
    let mut __sh_pbuf10: Vec<u8> = Vec::new();
    {
    let __sh_oldout11 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("line1\nline2\nTARGET\nline4\nline5\n".as_bytes());
    __sh_pbuf10 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout11);
}
    let _ = __sh_spawn(&format!("{} > {}", "'grep' '-C' '1' 'TARGET'", __sh_q("/tmp/grep_out.txt")),Some(&__sh_pbuf10)); 
    println!("  -C 1 lines: {} (expected 3)", __sh_capture_rc(&format!("{} < {}", "'wc' '-l'", __sh_q("/tmp/grep_out.txt"))));
    print!("== File handling parameters ==\n");
    let _ = std::fs::write("/tmp/grep_file.txt", "content\n");
    { let __sh_buf = { let __sh_res = __sh_spawn_argv(&["grep","-c","content","/tmp/grep_file.txt"],None); __SH_RC.set(__sh_res); __sh_res == 0 } && {
print!("  -c file: OK\n");
(0) == 0
}; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if !__sh_buf {
        print!("  -c file: FAIL\n");
    }
    }
    { let __sh_buf = { let __sh_res = __sh_spawn_argv(&["grep","-l","content","/tmp/grep_file.txt"],None); __SH_RC.set(__sh_res); __sh_res == 0 } && {
print!("  -l: found\n");
(0) == 0
}; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if !__sh_buf {
        print!("  -l: not found\n");
    }
    }
    { let __sh_buf = { let __sh_res = __sh_spawn_argv(&["grep","-L","nonexistent","/tmp/grep_file.txt"],None); __SH_RC.set(__sh_res); __sh_res == 0 } && {
print!("  -L: not found (correct)\n");
(0) == 0
}; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if !__sh_buf {
        print!("  -L: found (wrong)\n");
    }
    }
    print!("== Output formatting parameters ==\n");
    matched = {
    let __cap_oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let (__sh_mapped, __sh_res) = { let __sh_text = "text with pattern in it"; let __sh_num = __sh_text.matches("pattern").count(); (if __sh_num == 0 { String::new() } else { vec!["pattern"; __sh_num].join("\n") }, if __sh_num == 0 { 1 } else { 0 }) };
    if !__sh_mapped.is_empty() { __sh_print_words(&[vec![__sh_mapped]], true); }
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __cap_oldout);
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("  -o match: '{}' (expected 'pattern')", matched);
    let lineno = {
    let __cap_oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf12: Vec<u8> = Vec::new();
    {
    let __sh_oldout13 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("text with pattern in it\n".as_bytes());
    __sh_pbuf12 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout13);
}
    let _ = __sh_spawn(&format!("{}|{}", "'grep' '-n' 'pattern'", "'cut' '-d' ':' '-f' '1'"),Some(&__sh_pbuf12)); 
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __cap_oldout);
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("  -n line: {} (expected 1)", lineno);
    print!("== Recursive parameters ==\n");
    { let __sh_buf = {
{
    let mut __sh_status: i32 = 0;
    for __sh_path in &vec!["/tmp/grep_sub".to_string()] {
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
    __SH_RC.set(__sh_status);
}
__SH_RC.get() == 0
}; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if __sh_buf {
        {
            let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
            __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create("/tmp/grep_sub/file.txt").unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
            __sh_sink("subfile content\n".as_bytes());
            __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
        }
    }
    }
    let found = {
    let __cap_oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf14: Vec<u8> = Vec::new();
    let _ = __sh_spawn(&format!("{}|{}", format!("{} 2> {}", "'grep' '-r' 'subfile' '/tmp/grep_sub'", __sh_q("/dev/null")), "'wc' '-l'"),Some(&__sh_pbuf14)); 
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __cap_oldout);
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("  -r recursive: {} files matched (expected 1)", found);
    {
        let mut __sh_status: i32 = 0;
        let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
            std::io::ErrorKind::NotFound => "No such file or directory".into(),
            std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
            std::io::ErrorKind::AlreadyExists => "File exists".into(),
            std::io::ErrorKind::IsADirectory => "Is a directory".into(),
            std::io::ErrorKind::NotADirectory => "Not a directory".into(),
            _ => __e.to_string() } };
        for __sh_path in &vec!["/tmp/grep_sub".to_string()] {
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
    print!("== Line length parameters ==\n");
    shv!(__SHV_longline, |v| *v.borrow_mut() = {
    let __cap_oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_print_words(&[vec!["aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa".to_string()]], false);
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __cap_oldout);
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
});
    { let __sh_buf = {
let mut __sh_pbuf15: Vec<u8> = Vec::new();
{
    let __sh_oldout16 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_print_words(&[vec![shv!(__SHV_longline, |v| v.borrow().clone())]], true);
    __sh_pbuf15 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout16);
}
(__sh_spawn(&format!("{} > {}", "'grep' '-m' '1' 'a'", __sh_q("/dev/null")),Some(&__sh_pbuf15))) == 0
} && {
print!("  -m 1 (long line): OK\n");
(0) == 0
}; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if !__sh_buf {
        print!("  -m 1 (long line): FAIL\n");
    }
    }
    print!("== Word-regexp and line-regexp parameters ==\n");
    let mut __sh_pbuf17: Vec<u8> = Vec::new();
    {
    let __sh_oldout18 = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("foo\nfoobar\nbar\n".as_bytes());
    __sh_pbuf17 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __sh_oldout18);
}
    let _ = __sh_spawn(&format!("{} > {}", "'grep' '-w' 'foo'", __sh_q("/tmp/grep_out.txt")),Some(&__sh_pbuf17)); 
    println!("  -w word match lines: {} (expected 1)", __sh_capture_rc(&format!("{} < {}", "'wc' '-l'", __sh_q("/tmp/grep_out.txt"))));
    {
        let mut __sh_status: i32 = 0;
        let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
            std::io::ErrorKind::NotFound => "No such file or directory".into(),
            std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
            std::io::ErrorKind::AlreadyExists => "File exists".into(),
            std::io::ErrorKind::IsADirectory => "Is a directory".into(),
            std::io::ErrorKind::NotADirectory => "Not a directory".into(),
            _ => __e.to_string() } };
        for __sh_path in &vec!["/tmp/grep_file.txt".to_string(), "/tmp/grep_out.txt".to_string()] {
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
