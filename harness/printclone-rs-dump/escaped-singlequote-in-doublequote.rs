#![allow(non_upper_case_globals)]
use std::sync::Mutex;
use std::cell::RefCell;

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

thread_local! {
static __SHV_conffile: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_pkg: RefCell<String> = const { RefCell::new(String::new()) };
}

fn __sh_sink(b: &[u8]) {
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    shv!(__SHV_pkg, |v| *v.borrow_mut() = "dummy".to_string());
    shv!(__SHV_conffile, |v| *v.borrow_mut() = "test".to_string());
    let x = {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    let mut __sh_pbuf0: Vec<u8> = Vec::new();
    let _ = '__b:{let mut a=std::process::Command::new("dpkg-query");
        a.args(["-W","-f=${Conffiles}",&*(shv!(__SHV_pkg, |v| v.borrow().clone()))]);
        a.stdout(std::process::Stdio::piped()).stdin(std::process::Stdio::piped());
        let Ok(mut a)=a.spawn()else{break '__b 127
        };
        let mut b=std::process::Command::new("sed");
        b.args(["-n","-e",&*(format!("\\' {} ' {{ s/ obsolete$//; s/.* //; p }}", shv!(__SHV_conffile, |v| v.borrow().clone())))]);
        b.stdin(a.stdout.take().unwrap());
        b.stdout(std::process::Stdio::piped());
        let Ok(mut b)=b.spawn()else{let _=a.wait();
        break '__b 127
        };
        let _=std::io::Write::write_all(&mut a.stdin.take().unwrap(),&__sh_pbuf0);
        let o=b.wait_with_output().ok();
        let _=a.wait();
        if let Some(o)=&o{if !o.stdout.is_empty(){__sh_sink(&o.stdout);
        }}o.map_or(1,|o|o.status.code().unwrap_or(1))
        };
    let __sh_captured = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
    let mut __sh_str = String::from_utf8_lossy(&__sh_captured).to_string();
    while __sh_str.ends_with('\n') { __sh_str.pop(); }
    __sh_str
};
    print!("result=[{}]\n", x);
    print!("pkg=[dummy]\n");
    print!("conffile=[test]\n");
    std::process::ExitCode::SUCCESS
}
