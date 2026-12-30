
use std::cell::Cell;
thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
}

thread_local! { #[allow(non_upper_case_globals)] static __SHV_tmpf: std::cell::RefCell<String> = const { std::cell::RefCell::new(String::new()) }; }

fn __sh_mktemp(tmpl: &str) -> String {
    let t = if tmpl.is_empty() { format!("{}/tmp.XXXXXX", std::env::temp_dir().display()) } else { tmpl.into() };
    let b = t.trim_end_matches('X'); let n = t.len() - b.len();
    for i in 0..100000u64 { let s = format!("{}{:0w$x}", b, (std::process::id() as u64 + i * 0x9E37) & ((1u64 << (4 * n.min(16))) - 1), w = n);
        if (std::fs::File::create_new(&s).map(|_| ())).is_ok() { return s; } }
    String::new()
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    shv!(__SHV_tmpf, |v| *v.borrow_mut() = { let __sh_ch = __sh_mktemp("/tmp/heredoc_with_redirect_same_line.XXXXXX"); let _ = if __sh_ch.is_empty() { 1 } else { 0 }; __sh_ch });
    __SH_RC.set('__b:{let mut c=std::process::Command::new(["cat"][0]);
        c.args(&["cat"][1..]);
        match std::fs::File::create(&shv!(__SHV_tmpf, |v| v.borrow().clone())){Ok(f)=>{c.stdout(std::process::Stdio::from(f));
        },Err(_)=>break '__b 1
        }c.stdin(std::process::Stdio::piped());
        let Ok(mut ch)=c.spawn()else{break '__b 127
        };
        if let Some(d)=Some("hello world\n".as_bytes()){let _=std::io::Write::write_all(&mut ch.stdin.take().unwrap(),d);
        }ch.wait().map_or(1,|s|s.code().unwrap_or(1))
        });
    print!("heredoc+same-line-redirect content=[{}]\n", { let __sh_ch = {
        let o = vec![shv!(__SHV_tmpf, |v| v.borrow().clone())].into_iter().map(|p| std::fs::read(p).ok()).collect::<Option<Vec<Vec<u8>>>>().map(|v| {
        let mut o = String::from_utf8_lossy(&v.concat()).into_owned();
        while o.ends_with('\n') { o.pop();
        } o 
        });
        o 
        };__sh_ch.unwrap_or_default() });
    {
        let mut __sh_status: i32 = 0;
        let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
            std::io::ErrorKind::NotFound => "No such file or directory".into(),
            std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
            std::io::ErrorKind::AlreadyExists => "File exists".into(),
            std::io::ErrorKind::IsADirectory => "Is a directory".into(),
            std::io::ErrorKind::NotADirectory => "Not a directory".into(),
            _ => __e.to_string() } };
        for __sh_path in &vec![shv!(__SHV_tmpf, |v| v.borrow().clone())] {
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
