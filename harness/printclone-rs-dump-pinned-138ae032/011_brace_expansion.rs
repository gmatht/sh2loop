fn __sh_q(s: &str) -> String { format!("'{}'", s.replace('\'', "'\\''")) }

fn __sh_exec_child(mut c: std::process::Command) -> i32 {
    let _ = std::io::Write::flush(&mut std::io::stdout());
    c.spawn().map_or(1, |mut ch| ch.wait().map_or(1, |s| s.code().unwrap_or(1)))
}

fn __sh_spawn_argv(argv: &[&str]) -> i32 {
    if argv.is_empty() { return 0; }
    let mut c = std::process::Command::new(argv[0]);
    c.args(&argv[1..]);
    __sh_exec_child(c)
}

fn __sh_glob(pat: &str) -> Vec<String> {
    fn gm(p: &[u8], t: &[u8]) -> bool { if p.is_empty() { return t.is_empty(); } match p[0] { b'*' => (0..=t.len()).any(|i| gm(&p[1..], &t[i..])), b'?' => !t.is_empty() && gm(&p[1..], &t[1..]), c => !t.is_empty() && t[0] == c && gm(&p[1..], &t[1..]) } }
    let (d, b) = match pat.rfind('/') { Some(i) => (&pat[..=i], &pat[i + 1..]), None => ("", pat) };
    let mut h: Vec<String> = std::fs::read_dir(if d.is_empty() { "." } else { d }).map(|r| r.flatten().filter_map(|e| { let n = e.file_name().to_string_lossy().into_owned(); ((!n.starts_with('.') || b.starts_with('.')) && gm(b.as_bytes(), n.as_bytes())).then(|| format!("{}{}", d, n)) }).collect()).unwrap_or_default();
    if h.is_empty() { return vec![pat.to_string()]; } h.sort(); h.dedup(); h
}

fn main() -> std::process::ExitCode {
    print!("== Basic brace expansion ==\n");
    print!("1 2 3 4 5\n");
    print!("a b c\n");
    print!("00 02 04\n");
    print!("== Advanced brace expansion ==\n");
    print!("a1 a2 a3 b1 b2 b3 c1 c2 c3\n");
    print!("1 3 5 7 9\n");
    print!("a d g j m p s v y\n");
    print!("== Practical examples ==\n");
    {
        let mut __sh_status: i32 = 0;
        let err_text = |__e: &std::io::Error| -> String { match __e.kind() {
            std::io::ErrorKind::NotFound => "No such file or directory".into(),
            std::io::ErrorKind::PermissionDenied => "Permission denied".into(),
            std::io::ErrorKind::AlreadyExists => "File exists".into(),
            std::io::ErrorKind::IsADirectory => "Is a directory".into(),
            std::io::ErrorKind::NotADirectory => "Not a directory".into(),
            _ => __e.to_string() } };
        for __sh_path in &vec!["file_001.txt".to_string(), "file_002.txt".to_string(), "file_003.txt".to_string(), "file_004.txt".to_string(), "file_005.txt".to_string()] {
            match std::fs::OpenOptions::new().create(true).append(true).open(__sh_path) {
                Ok(__sh_field) => { let _ = __sh_field.set_modified(std::time::SystemTime::now()); }
                // `touch DIR` is a legal time update: append-open refuses a
                // directory, so the directory is opened read-only for the same
                // `set_modified` (bash succeeds here; without this the arm would
                // print a diagnostic bash never prints).
                Err(__sh_err) if __sh_err.kind() == std::io::ErrorKind::IsADirectory => {
                    match std::fs::File::open(__sh_path) {
                        Ok(__sh_field) => { let _ = __sh_field.set_modified(std::time::SystemTime::now()); }
                        Err(__sh_err) => {
                            eprintln!("touch: cannot touch '{}': {}", __sh_path, err_text(&__sh_err));
                            __sh_status = 1;
                        }
                    }
                }
                Err(__sh_err) => {
                    eprintln!("touch: cannot touch '{}': {}", __sh_path, err_text(&__sh_err));
                    __sh_status = 1;
                }
            }
        }
    }
    let _ = __sh_spawn_argv(&[vec!["ls".to_string()], __sh_glob("file_*.txt")].concat().iter().map(String::as_str).collect::<Vec<_>>()); 
    let _ = {let mut c = std::process::Command::new("bash");
    c.args(["-c", &((&[vec!["rm".to_string()], __sh_glob("file_*.txt")].concat().iter().map(String::as_str).collect::<Vec<_>>()).iter().map(|w| __sh_q(w)).collect::<Vec<_>>().join(" "))]);
    __sh_exec_child(c)}; 
    println!("brace_expand: {}", "1 2 3 4 5");
    std::process::ExitCode::SUCCESS
}
