use std::cell::Cell;

fn main() -> std::process::ExitCode {
    let __SH_RC: Cell<i32> = Cell::new(0);
    {
let mut __sh_cur: String = ("select\n").to_string();
let mut __sh_rc: i32 = 0i32;
__sh_cur = { let __src = __sh_cur.clone(); let mut __end = __src.len(); let mut __n = 0usize; for (__i, __c) in __src.char_indices() { if __c == '\n' { __n += 1; if __n == 1 { __end = __i + 1; break; } } } __src[..__end].to_string() };
print!("{}", __sh_cur);
__SH_RC.set(__sh_rc);}
    println!("exit: {}", __SH_RC.get());
    std::process::ExitCode::SUCCESS
}
