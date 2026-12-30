use std::sync::{atomic::{AtomicI32, Ordering}, Mutex};
use std::cell::RefCell;

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);
static __SH_BG: Mutex<Vec<(u32, std::process::Child)>> = Mutex::new(Vec::new());
static __SH_BGTHREADS: Mutex<Vec<std::thread::JoinHandle<()>>> = Mutex::new(Vec::new());

static __SH_BGPID: AtomicI32 = AtomicI32::new(0);

thread_local! {
static __SHV_BGPID: RefCell<String> = const { RefCell::new(String::new()) };
}

fn __sh_q(s: &str) -> String { format!("'{}'", s.replace('\'', "'\\''")) }

fn __sh_wq(ws: &[&str]) -> String {
    ws.iter().map(|w| __sh_q(w)).collect::<Vec<_>>().join(" ")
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

fn __sh_spawn_argv(argv: &[&str], input: Option<&[u8]>) -> i32 {
    if argv.is_empty() { return 0; }
    let mut c = std::process::Command::new(argv[0]);
    c.args(&argv[1..]);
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
    { let __sh_res = std::env::set_current_dir("/tmp"); let _ = if __sh_res.is_ok() { 0 } else { 1 }; };
    let _ = std::fs::write("grep_p_routes.txt", "default via 10.0.0.1 dev eth0 proto dhcp src 10.0.0.1 metric 100\n");
    let _ = std::fs::write("grep_p_routes2.txt", "default via 10.7.7.7 dev vpn_se proto static\n");
    print!("-- functions.sh / softy: lookbehind -o extraction --\n");
    #[allow(non_snake_case)] let DEFAULT_ADAPTER = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf0: Vec<u8> = Vec::new();
    let _ = __sh_spawn(&format!("{}|{}", format!("{}|{}", format!("{}|{}", "'grep' 'default' 'grep_p_routes.txt'", "'tail' '-1'"), "'grep' '-Eo' 'dev ([^[:space:]]+)'"), "'sed' 's/^dev //'"),Some(&__sh_pbuf0)); 
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("adapter=[{}]", DEFAULT_ADAPTER);
    print!("-- jobs.sh: lookbehind -o + grep -v + head -1 --\n");
    #[allow(non_snake_case)] let ADAPTER = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf1: Vec<u8> = Vec::new();
    let _ = __sh_spawn(&format!("{}|{}", format!("{}|{}", format!("{}|{}", format!("{}|{}", "'grep' 'default' 'grep_p_routes2.txt'", "'grep' '-Eo' 'dev ([^[:space:]]+)'"), "'sed' 's/^dev //'"), "'grep' '-v' 'vpn_se'"), "'head' '-1'"),Some(&__sh_pbuf1)); 
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("adapter2=[{}]", { let __sh_value = ADAPTER.clone(); if __sh_value.is_empty() { "EMPTY".to_string() } else { __sh_value.to_string() } });
    #[allow(non_snake_case)] let ADAPTER3 = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf2: Vec<u8> = Vec::new();
    let _ = __sh_spawn(&format!("{}|{}", format!("{}|{}", format!("{}|{}", format!("{}|{}", "'grep' 'default' 'grep_p_routes.txt' 'grep_p_routes2.txt'", "'grep' '-Eo' 'dev ([^[:space:]]+)'"), "'sed' 's/^dev //'"), "'grep' '-v' 'vpn_se'"), "'head' '-1'"),Some(&__sh_pbuf2)); 
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("adapter3=[{}]", { let __sh_value = ADAPTER3.clone(); if __sh_value.is_empty() { "EMPTY".to_string() } else { __sh_value.to_string() } });
    print!("-- snap-debug-info.sh: non-capturing group + \\s, -o --\n");
    let _ = std::fs::write("grep_p_snap.txt", "ID Status When\n1 Doing now\n2 Error now\n3 Doing now\n4 Error later\n");
    #[allow(non_snake_case)] let DOINGS = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf3: Vec<u8> = Vec::new();
    let _ = __sh_spawn(&format!("{}|{}", format!("{}|{}", format!("{}|{}", "'cat' 'grep_p_snap.txt'", "'tail' '-n' '+2'"), "'grep' '-Eo' '([0-9]+[[:space:]]+Doing)'"), "'awk' '{print $1}'"),Some(&__sh_pbuf3)); 
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("doings=[{}]", DOINGS);
    #[allow(non_snake_case)] let ERRORS = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf4: Vec<u8> = Vec::new();
    let _ = __sh_spawn(&format!("{}|{}", format!("{}|{}", format!("{}|{}", "'cat' 'grep_p_snap.txt'", "'tail' '-n' '+2'"), "'grep' '-Eo' '([0-9]+[[:space:]]+Error)'"), "'awk' '{print $1}'"),Some(&__sh_pbuf4)); 
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("errors=[{}]", ERRORS);
    print!("-- softy: FQDN validation pattern (kept as grep -P) --\n");
    #[allow(non_snake_case)] let mut N = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf5: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("sub.example.com\n".as_bytes());
    __sh_pbuf5 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    let _ = __sh_spawn_argv(&["grep", "-P", "-c", "(?=^.{1,254}$)(^(?>(?!\\d+\\.)[a-zA-Z0-9_\\-]{1,63}\\.?)+(?:[a-zA-Z]{2,})$)"],Some(&__sh_pbuf5)); 
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("fqdn-count={}", N);
    N = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf7: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("192.168.1.1\n".as_bytes());
    __sh_pbuf7 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    let _ = __sh_spawn_argv(&["grep", "-P", "-c", "(?=^.{1,254}$)(^(?>(?!\\d+\\.)[a-zA-Z0-9_\\-]{1,63}\\.?)+(?:[a-zA-Z]{2,})$)"],Some(&__sh_pbuf7)); 
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("ip-count={}", N);
    print!("-- memtester.sh / terminateProcess.sh: pgrep -P (untouched) --\n");
    let __sh_bgthread = std::thread::spawn(move || {
    std::thread::sleep(std::time::Duration::from_secs_f64(("0.01").trim().parse::<f64>().unwrap_or(0.0).max(0.0)));
});
__SH_BGTHREADS.lock().unwrap().push(__sh_bgthread);
    shv!(__SHV_BGPID, |v| *v.borrow_mut() = { let __sh_bgpid = __SH_BGPID.load(Ordering::Relaxed); if __sh_bgpid == 0 { String::new() } else { __sh_bgpid.to_string() } });
    #[allow(non_snake_case)] let CPID = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    { let __sh_buf = {
(__sh_spawn(&format!("{} 2> {}", __sh_wq(&["pgrep", "-P", &*(shv!(__SHV_BGPID, |v| v.borrow().clone())), "no-such-name-xyz"]), __sh_q("/dev/null")),None)) == 0
};  if !__sh_buf {
    }
    }
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    println!("pgrep-no-match=[{}]", { let __sh_value = CPID.clone(); if __sh_value.is_empty() { "EMPTY".to_string() } else { __sh_value.to_string() } });
    {
        { for (_, mut h) in std::mem::take(&mut *__SH_BG.lock().unwrap()) { let _ = h.wait(); }
    for th in std::mem::take(&mut *__SH_BGTHREADS.lock().unwrap()) { let _ = th.join(); } }
    }
    {}
    std::process::exit(0);
}
