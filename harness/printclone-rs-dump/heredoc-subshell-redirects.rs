#![allow(non_upper_case_globals)]
use std::sync::Mutex;
use std::cell::RefCell;

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);
static __SH_STDIN: Mutex<Option<Box<dyn std::io::Read + Send>>> = Mutex::new(None);

thread_local! {
static __SH_OUTFILE_TL: RefCell<Option<std::fs::File>> = const { RefCell::new(None) };
static __SHV_var: RefCell<String> = const { RefCell::new(String::new()) };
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

fn __sh_sink(b: &[u8]) {
    if __SH_OUTFILE_TL.with(|v| v.borrow_mut().as_mut().is_some_and(|f| { let _ = std::io::Write::write_all(f, b); true })) { return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    shv!(__SHV_var, |v| *v.borrow_mut() = "test".to_string());
    {
        let __oldin = __SH_STDIN.lock().unwrap().take();
        *__SH_STDIN.lock().unwrap() = Some(Box::new(std::io::Cursor::new("the body\n".to_string().into_bytes())));
        let __oldout = __SH_OUTFILE_TL.with(|v| v.borrow_mut().take());
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = Some(std::fs::File::create("/dev/null").unwrap_or_else(|_| std::fs::File::open("/dev/null").unwrap())));
        let _ = {let mut c = std::process::Command::new("bash");
        c.args(["-c", &format!("{}", shv!(__SHV_var, |v| v.borrow().clone()))]);
        let (out, rc) = __sh_exec_child(c, None);
        __sh_sink(&out);
        rc}; 
        *__SH_STDIN.lock().unwrap() = __oldin;
        __SH_OUTFILE_TL.with(|v| *v.borrow_mut() = __oldout);
    }
    print!("heredoc+subshell+redirect ran OK\n");
    print!("var=[{}]\n", shv!(__SHV_var, |v| v.borrow().clone()));
    std::process::ExitCode::SUCCESS
}
