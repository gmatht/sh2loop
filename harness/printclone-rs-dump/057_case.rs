#![allow(non_upper_case_globals)]
use std::cell::{Cell, RefCell};

thread_local! {
static __SHV_filename: RefCell<String> = const { RefCell::new(String::new()) };
}

fn __sh_spawn_argv(argv: &[&str]) -> i32 {
    if argv.is_empty() { return 0; }
    let mut c = std::process::Command::new(argv[0]);
    c.args(&argv[1..]);
    let _ = std::io::Write::flush(&mut std::io::stdout()); (c).spawn().map_or(1, |mut ch| ch.wait().map_or(1, |s| s.code().unwrap_or(1)))
}

fn __sh_match_class(pat: &str, s: &str) -> bool {
    let pat = pat.split('\0').next().unwrap_or(pat);
    let p: Vec<char> = pat.chars().collect();
    fn one(p: &[char], pi: usize, c: char) -> Option<usize> {
        match *p.get(pi)? {
            '*' => None,
            '?' => Some(pi + 1),
            '[' => {
                let mut j = pi + 1;
                let neg = j < p.len() && (p[j] == '!' || p[j] == '^');
                j += neg as usize;
                let (mut hit, mut first) = (false, true);
                while j < p.len() && (p[j] != ']' || first) {
                    let step = if j + 2 < p.len() && p[j + 1] == '-' && p[j + 2] != ']' { 3 } else { 1 };
                    if p[j] <= c && c <= p[j + step - 1] { hit = true; }
                    first = false; j += step;
                }
                if hit != neg { Some(if j < p.len() { j + 1 } else { j }) } else { None }
            }
            ch => if ch == c { Some(pi + 1) } else { None },
        }
    }
    let t: Vec<char> = s.chars().collect();
    let (mut pi, mut ti, mut star, mut mark) = (0usize, 0usize, usize::MAX, 0usize);
    while ti < t.len() {
        if let Some(next) = one(&p, pi, t[ti]) { pi = next; ti += 1; }
        else if p.get(pi) == Some(&'*') { star = pi; mark = ti; pi += 1; }
        else if star != usize::MAX { pi = star + 1; mark += 1; ti = mark; }
        else { return false; }
    }
    while p.get(pi) == Some(&'*') { pi += 1; }
    pi == p.len()
}

macro_rules! shv { ($m:expr, $f:expr) => { $m.with($f) }; }

#[allow(non_upper_case_globals)]
fn main() -> std::process::ExitCode {
    let __sh_arg = |i: usize| std::env::args().nth(i + 1).unwrap_or_default();
    print!("=== Basic Case Statement Example ===\n");
    if __sh_arg(0) == "start" {
        print!("Starting the service...\n");
    } else if __sh_arg(0) == "stop" {
        print!("Stopping the service...\n");
    } else if __sh_arg(0) == "restart" {
        print!("Restarting the service...\n");
    } else {
        println!("Usage: {} {{start|stop|restart}}", std::env::args().next().unwrap_or_default());
        {}
        std::process::exit(1);
    }
    print!("=== Case Statement with Pattern Matching ===\n");
    shv!(__SHV_filename, |v| *v.borrow_mut() = __sh_arg(1));
    if shv!(__SHV_filename, |v| v.borrow().clone()).ends_with(".txt") {
        println!("Processing text file: {}", shv!(__SHV_filename, |v| v.borrow().clone()));
    } else if shv!(__SHV_filename, |v| v.borrow().clone()).ends_with(".sh") {
        println!("Processing shell script: {}", shv!(__SHV_filename, |v| v.borrow().clone()));
    } else if shv!(__SHV_filename, |v| v.borrow().clone()).ends_with(".py") {
        println!("Processing Python file: {}", shv!(__SHV_filename, |v| v.borrow().clone()));
    } else {
        println!("Unknown file type: {}", shv!(__SHV_filename, |v| v.borrow().clone()));
    }
    print!("=== Case Statement with Multiple Patterns ===\n");
    if (((__sh_arg(2) == "help") || (__sh_arg(2) == "h")) || (__sh_arg(2) == "-h")) || (__sh_arg(2) == "--help") {
        print!("Help information:\n");
        print!("  start  - Start the service\n");
        print!("  stop   - Stop the service\n");
        print!("  status - Show service status\n");
    } else if (((__sh_arg(2) == "status") || (__sh_arg(2) == "s")) || (__sh_arg(2) == "-s")) || (__sh_arg(2) == "--status") {
        print!("Service status: Running\n");
    } else {
        println!("Unknown option: {}", __sh_arg(2));
    }
    print!("=== Case Statement with Character Classes ===\n");
    if __sh_match_class("[0-9]", &__sh_arg(3)) {
        println!("Single digit: {}", __sh_arg(3));
    } else if __sh_match_class("[a-z]", &__sh_arg(3)) {
        println!("Lowercase letter: {}", __sh_arg(3));
    } else if __sh_match_class("[A-Z]", &__sh_arg(3)) {
        println!("Uppercase letter: {}", __sh_arg(3));
    } else if __sh_match_class("[0-9][0-9]", &__sh_arg(3)) {
        println!("Two digit number: {}", __sh_arg(3));
    } else {
        println!("Other character: {}", __sh_arg(3));
    }
    print!("=== Case Statement with Default Action ===\n");
    if __sh_arg(4) == "red" {
        print!("Color is red\n");
    } else if __sh_arg(4) == "green" {
        print!("Color is green\n");
    } else if __sh_arg(4) == "blue" {
        print!("Color is blue\n");
    }
    print!("=== Case Statement with Commands ===\n");
    if __sh_arg(5) == "ls" {
        let _ = __sh_spawn_argv(&["ls", "-l", "-a"]); 
    } else if __sh_arg(5) == "date" {
        let _ = __sh_spawn_argv(&["date"]); 
    } else if __sh_arg(5) == "pwd" {
        println!("{}", std::env::current_dir().map(|p| p.display().to_string()).unwrap_or_default());
    } else if __sh_arg(5) == "whoami" {
        let _ = __sh_spawn_argv(&["whoami"]); 
    } else {
        print!("Available commands: ls, date, pwd, whoami\n");
        
    }
    std::process::ExitCode::from(0 as u8)
}
