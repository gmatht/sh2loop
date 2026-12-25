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
    print!("== [[ pattern and regex ]]\n");
    { let __sh_buf = "file.txt".to_string().ends_with(".txt"); __SH_RC.set(if __sh_buf { 0 } else { 1 }); if __sh_buf {
        print!("pattern-match\n");
    }
    }
    { let __sh_buf = { let __sh_mapped = __sh_regex("file.txt", "^file\\.[a-z]+$", ""); match __sh_mapped { Some(__sh_mapped) => __sh_mapped, None => { __SH_RC.set(2); false } } }; __SH_RC.set(if __sh_buf { 0 } else { 1 }); if __sh_buf {
        print!("regex-match\n");
        __SH_RC.set(0);
    }
    }
    std::process::ExitCode::from(__SH_RC.get() as u8)
}
