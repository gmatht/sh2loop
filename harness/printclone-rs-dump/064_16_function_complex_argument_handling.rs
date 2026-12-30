#![allow(non_upper_case_globals)]
use std::sync::atomic::{AtomicBool, Ordering};
use std::cell::{Cell, RefCell};


static __SH_ARITH_ERR: AtomicBool = AtomicBool::new(false);

thread_local! {
static __SHV_file: RefCell<String> = const { RefCell::new(String::new()) };
static __SHV_files: RefCell<Vec<String>> = const { RefCell::new(Vec::new()) };
}

fn main() -> std::process::ExitCode {
    { let __sh_operand: Vec<String> = vec!["file1.txt".to_string(), "file2.txt".to_string(), "nonexistent.txt".to_string()]; process_files(&__sh_operand); }
    std::process::ExitCode::from(0 as u8)
}

#[allow(dead_code)]
fn process_files(__argv: &[String]) {
    shv!(__SHV_files, |v| *v.borrow_mut() = __argv.to_vec());
    let mut count = 0;
    
    let __sh_items4 = shv!(__SHV_files, |v| v.borrow().clone());
    let mut __sh_index5: usize = 0;
    loop {
    if !(__sh_index5 < __sh_items4.len()) { break; }
        shv!(__SHV_file, |v| *v.borrow_mut() = __sh_items4[__sh_index5].clone());
        if std::path::Path::new(&shv!(__SHV_file, |v| v.borrow().clone())).is_file() {
            let __sh_arith_value6 = { let __sh_out = count; count = count +1; __sh_out };
            let __sh_num7 = if __SH_ARITH_ERR.swap(false, Ordering::Relaxed) { 0 } else { __sh_arith_value6 };
            let _ = if __sh_num7 != 0 { 0 } else { 1 }; 
            println!("Processing: {}", shv!(__SHV_file, |v| v.borrow().clone()));
            
        } else {
            
        }
    __sh_index5 += 1;
    }
    println!("Total files processed: {}", count);
    
}
