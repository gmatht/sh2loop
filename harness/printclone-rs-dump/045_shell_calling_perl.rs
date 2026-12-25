use std::sync::Mutex;
use std::cell::RefCell;

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

thread_local! {
static __SHV_SHELL_VAR: RefCell<String> = const { RefCell::new(String::new()) };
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

fn __sh_spawn(cmd: &str, input: Option<&[u8]>) -> i32 {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]);
    let (out, rc) = __sh_exec_child(c, input);
    __sh_sink(&out);
    rc
}

fn __sh_sink(b: &[u8]) {
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    print!("Warmup 1\n");
    let mut __sh_pbuf0: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("apple\n".as_bytes());
    __sh_pbuf0 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    let _ = __sh_spawn("'perl' '-ne' 'print \"Fruit: $_\\n\"'",Some(&__sh_pbuf0)); 
    print!("=== Example 1: Simple Perl one-liner ===\n");
    let _ = __sh_spawn("'perl' '-e' 'print \"Hello from Perl!\\n\"'",None); 
    print!("\n=== Example 2: Perl with arguments ===\n");
    let _ = __sh_spawn("'perl' '-e' 'foreach $arg (@ARGV) { print \"Argument: $arg\\n\" }' 'first' 'second' 'third'",None); 
    print!("\n=== Example 3: Perl processing shell variables ===\n");
    shv!(__SHV_SHELL_VAR, |v| *v.borrow_mut() = "Hello World".to_string());
    let _ = __sh_spawn("'perl' '-e' 'print \"Shell variable: $ENV{SHELL_VAR}\\n\"'",None); 
    std::env::set_var("SHELL_VAR", &shv!(__SHV_SHELL_VAR, |v| v.borrow().clone()));
    let _ = __sh_spawn("'perl' '-e' 'print \"Shell variable: $ENV{SHELL_VAR}\\n\"'",None); 
    print!("\n=== Example 4: Perl reading from pipeline ===\n");
    let mut __sh_pbuf2: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("apple\nbanana\ncherry\n".as_bytes());
    __sh_pbuf2 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    let _ = __sh_spawn("'perl' '-ne' 'chomp; print \"Fruit: $_\\n\"'",Some(&__sh_pbuf2)); 
    print!("\n=== Example 5: Perl script with here document ===\n");
    std::process::ExitCode::from((__sh_spawn("'perl'",Some("use strict;\nuse warnings;\n\nmy @numbers = (1, 2, 3, 4, 5);\nmy $sum = 0;\n\nforeach my $num (@numbers) {\n    $sum += $num;\n    print \"Added $num, sum is now $sum\\n\";\n}\n\nprint \"Final sum: $sum\\n\";\n".as_bytes()))) as u8)
}
