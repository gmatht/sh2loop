thread_local! { #[allow(non_upper_case_globals)] static __SHV_array: std::cell::RefCell<Vec<String>> = const { std::cell::RefCell::new(Vec::new()) }; }

fn __sh_capture_rc(cmd: &str) -> String {
    let mut c = std::process::Command::new("bash");
    c.args(["-c", cmd]).stdout(std::process::Stdio::piped());
    c.spawn().map_or(String::new(), |mut ch| ch.wait_with_output().map_or(String::new(), |o| String::from_utf8_lossy(&o.stdout).trim_end_matches('\n').to_string()))
}

fn __sh_regex(text: &str, pat: &str, flags: &str) -> Option<bool> {
    let pat = if flags.contains('i') { format!("(?i){pat}") } else { pat.to_string() };
    match regex::Regex::new(&pat) {
        Ok(re) => Some(re.is_match(text)),
        Err(_) => None,
    }
}

fn __sh_regex_rc(t: &str, p: &str, f: &str) -> bool {
    match __sh_regex(t, p, f) {
        Some(m) => m,
        None => {  false }
    }
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    if (__sh_regex_rc(&std::env::var("var").unwrap_or_default().to_string(), "^[0-9]+$", "") && std::env::var("var").unwrap_or_default().trim().parse::<i64>().unwrap_or(0) > 0) && std::path::Path::new(&std::env::var("file").unwrap_or_default()).is_file() {
        if __sh_regex_rc(&std::env::var("array[@]").unwrap_or_default().to_string(), "value", "") || shv!(__SHV_array, |v| v.borrow().len() as i64) > 5 {
            if !__sh_capture_rc(&"echo \"$var\" | grep -q \"pattern\"").is_empty() {
                print!("Deeply nested condition met\n");
            } else {
            }
        } else {
        }
    } else {
    }
    std::process::ExitCode::SUCCESS
}
