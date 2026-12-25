use std::cell::Cell;

fn main() -> std::process::ExitCode {
    let __SH_RC: Cell<i32> = Cell::new(0);
    if std::path::Path::new("/etc/passwd").is_file() {
        {
let mut __sh_cur: String = ("").to_string();
let mut __sh_rc: i32 = 0i32;
let __sh_strerr = |__e: &std::io::Error| -> String { match __e.kind() { std::io::ErrorKind::NotFound => "No such file or directory".to_string(), std::io::ErrorKind::PermissionDenied => "Permission denied".to_string(), std::io::ErrorKind::IsADirectory => "Is a directory".to_string(), _ => __e.to_string() } };
__sh_cur = match std::fs::read_to_string("/etc/passwd") { Ok(__s) => __s, Err(__e) => { eprintln!("cat: {}: {}", "/etc/passwd", __sh_strerr(&__e)); String::new() } };
__sh_cur = { let __src = __sh_cur.clone(); let mut __end = __src.len(); let mut __n = 0usize; for (__i, __c) in __src.char_indices() { if __c == '\n' { __n += 1; if __n == 3 { __end = __i + 1; break; } } } __src[..__end].to_string() };
__sh_cur = { let __src = __sh_cur.clone(); let __d: char = ':'; let mut __o = String::new(); if !__src.is_empty() { let __body = __src.strip_suffix('\n') .unwrap_or(&__src).to_string(); for __l in __body.split('\n') { if !__l.contains(__d) { __o.push_str(__l); } else { __o.push_str(&__l.split(__d).enumerate() .filter(|(i, _)| [0].contains(i)) .map(|(_, f)| f).collect::<Vec<&str>>().join(&__d.to_string())); } __o.push('\n'); } } __o };
print!("{}", __sh_cur);
__SH_RC.set(__sh_rc);}
    } else {
        print!("not found\n");
        __SH_RC.set(0);
    }
    println!("exit: {}", __SH_RC.get());
    std::process::ExitCode::SUCCESS
}
