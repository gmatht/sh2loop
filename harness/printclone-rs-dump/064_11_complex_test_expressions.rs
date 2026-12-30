use std::cell::Cell;


fn __sh_regex(text: &str, pat: &str, flags: &str) -> Option<bool> {
    let pat = if flags.contains('i') { format!("(?i){pat}") } else { pat.to_string() };
    match regex::Regex::new(&pat) {
        Ok(re) => Some(re.is_match(text)),
        Err(_) => None,
    }
}

fn main() -> std::process::ExitCode {
    let __SH_RC: Cell<i32> = Cell::new(0);
    if { let __sh_mapped = __sh_regex("42", "^[0-9]+$", ""); match __sh_mapped { Some(__sh_mapped) => __sh_mapped, None => { __SH_RC.set(2); false } } } && ("debug" == "test") || ("debug" == "debug") {
        print!("Valid input\n");
    } else {
        __SH_RC.set(0);
    }
    std::process::ExitCode::from(__SH_RC.get() as u8)
}
