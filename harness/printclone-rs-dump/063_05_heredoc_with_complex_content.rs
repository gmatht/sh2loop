use std::sync::Mutex;

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

fn __sh_sink(b: &[u8]) {
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

fn main() -> std::process::ExitCode {
    let mut __sh_pbuf0: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    { let __sh_c = "# This is a comment\n$(echo \"Command substitution\")\n${var:-default}\n$(( 1 + 2 * 3 ))\n".to_string(); __sh_sink(__sh_c.as_bytes()); }
    __sh_pbuf0 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    std::process::ExitCode::from(('__b:{let mut a=std::process::Command::new("grep");
        a.args(["-v","^#"]);
        a.stdout(std::process::Stdio::piped()).stdin(std::process::Stdio::piped());
        let _=std::io::Write::flush(&mut std::io::stdout());
        let Ok(mut a)=a.spawn()else{break '__b 127
        };
        let mut b=std::process::Command::new("sed");
        b.args(["s/^/  /"]);
        b.stdin(a.stdout.take().unwrap());
        let Ok(mut b)=b.spawn()else{let _=a.wait();
        break '__b 127
        };
        let _=std::io::Write::write_all(&mut a.stdin.take().unwrap(),&__sh_pbuf0);
        let _=a.wait();
        b.wait().map_or(1,|s|s.code().unwrap_or(1))
        }) as u8)
}
