#![allow(non_upper_case_globals)]
use std::sync::Mutex;
use std::cell::{Cell, RefCell};


static __SH_STDIN: Mutex<Option<Box<dyn std::io::Read + Send>>> = Mutex::new(None);

thread_local! {
static __SH_RC: Cell<i32> = Cell::new(0);
static __SHV_L: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_i: Cell<i64> = const { Cell::new(0) };
}

fn __sh_cap_bytes(cmd: &str, input: Option<&[u8]>) -> Vec<u8> {
    let mut c = std::process::Command::new("bash");
    c.arg("-c").arg(cmd);
    c.stdout(std::process::Stdio::piped());
    if input.is_some() { c.stdin(std::process::Stdio::piped()); }
    let Ok(mut ch) = c.spawn() else { return Vec::new() };
    if let (Some(data), Some(mut si)) = (input, ch.stdin.take()) { let _ = std::io::Write::write_all(&mut si, data); }
    ch.wait_with_output().map(|o| o.stdout).unwrap_or_default()
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    let mut __sh_pbuf0: Vec<u8> = Vec::new();
    __sh_pbuf0 = __sh_cap_bytes(&format!("{}|{}", "'yes' 'Line:LINE'", "'head' '-n' '100'"),Some(&__sh_pbuf0));
    {
    let __oldin = __SH_STDIN.lock().unwrap().take();
    *__SH_STDIN.lock().unwrap() = Some(Box::new(std::io::Cursor::new(__sh_pbuf0.clone())));
    let mut __sh_while_ran1 = false;
    let mut __sh_while_last2 = 0;
    while {
let (__sh_line, __sh_gotline) = {let mut br = std::io::BufReader::new(match __SH_STDIN.lock().unwrap().take() { Some(r) => r, None => Box::new(std::io::stdin()) });
let mut b: Vec<u8> = Vec::new();
use std::io::BufRead;
let n = br.read_until(b'\n', &mut b).unwrap_or(0);
*__SH_STDIN.lock().unwrap() = Some(Box::new(std::io::Cursor::new(br.buffer().to_vec())));
if b.last() == Some(&b'\n') { b.pop();
} (String::from_utf8_lossy(&b).to_string(), n > 0)};
let __sh_field: Vec<String> = vec![__sh_line.clone()];
shv!(__SHV_L, |v| *v.borrow_mut() = __sh_field.get(0).cloned().unwrap_or_default());
__SH_RC.set(if __sh_gotline { 0 } else { 1 });
__sh_gotline
} {
        __sh_while_ran1 = true;
        shv!(__SHV_i, |v| v.set(shv!(__SHV_i, |v| v.get()) + 1));
        println!("Line:{}", shv!(__SHV_i, |v| v.get()));
        __sh_while_last2 = (0);
    }
    if !__sh_while_ran1 { __SH_RC.set(0); } else { __SH_RC.set(__sh_while_last2); }
    *__SH_STDIN.lock().unwrap() = __oldin;
}
    std::process::ExitCode::from(__SH_RC.get() as u8)
}
