use std::sync::{atomic::{AtomicBool, Ordering}, Mutex};

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

fn __sh_sink(b: &[u8]) {
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

fn main() -> std::process::ExitCode {
    let __SH_ARITH_WORD_FAIL: AtomicBool = AtomicBool::new(false);
    print!("Testing nested command substitution...\n");
    let mut __sh_pbuf0: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    {if !__SH_ARITH_WORD_FAIL.swap(false, Ordering::Relaxed){__sh_sink((format!("Current dir: {}", {
        let __sh_value = std::env::var("PWD").unwrap_or_default();
        let __sh_v0 = {if (&["pwd"]).is_empty() { String::new()} else { let mut c = std::process::Command::new((&["pwd"])[0]);
        c.args(&(&["pwd"])[1..]);
        c.stdout(std::process::Stdio::piped());
        c.spawn().map_or(String::new(), |mut ch| ch.wait_with_output().map_or(String::new(), |o| String::from_utf8_lossy(&o.stdout).trim_end_matches('\n').to_string())) }};
        if __sh_value.is_empty() { __sh_v0 
        } else { __sh_value.to_string() 
        } })).as_bytes());
        __sh_sink(b"\n");
        }};
    __sh_pbuf0 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    std::process::ExitCode::from(('__b:{let mut a=std::process::Command::new("tr");
        a.args(["-d","/\\\\"]);
        a.stdout(std::process::Stdio::piped()).stdin(std::process::Stdio::piped());
        let _=std::io::Write::flush(&mut std::io::stdout());
        let Ok(mut a)=a.spawn()else{break '__b 127
        };
        let mut b=std::process::Command::new("grep");
        b.args(["-o",".....$"]);
        b.stdin(a.stdout.take().unwrap());
        let Ok(mut b)=b.spawn()else{let _=a.wait();
        break '__b 127
        };
        let _=std::io::Write::write_all(&mut a.stdin.take().unwrap(),&__sh_pbuf0);
        let _=a.wait();
        b.wait().map_or(1,|s|s.code().unwrap_or(1))
        }) as u8)
}
