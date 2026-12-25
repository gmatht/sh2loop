fn __sh_spawn_argv(argv: &[&str]) -> i32 {
    if argv.is_empty() { return 0; }
    let mut c = std::process::Command::new(argv[0]);
    c.args(&argv[1..]);
    let _ = std::io::Write::flush(&mut std::io::stdout()); (c).spawn().map_or(1, |mut ch| ch.wait().map_or(1, |s| s.code().unwrap_or(1)))
}

fn main() -> std::process::ExitCode {
    let _ = __sh_spawn_argv(&["bash", "examples/005_args.sh", "one"]); 
    let _ = __sh_spawn_argv(&["bash", "examples/005_args.sh", "one", "two"]); 
    let _ = __sh_spawn_argv(&["bash", "examples/005_args.sh", "one", "two", "three"]); 
    let _ = __sh_spawn_argv(&["bash", "examples/005_args.sh", "1"]); 
    let _ = __sh_spawn_argv(&["bash", "examples/005_args.sh", "1", "2", "3"]); 
    let _ = __sh_spawn_argv(&["bash", "examples/005_args.sh", "1", "two", "3"]); 
    let _ = __sh_spawn_argv(&["bash", "examples/005_args.sh", "A 'quoted' Sting"]); 
    let _ = __sh_spawn_argv(&["bash", "examples/005_args.sh", "A 'quoted' Sting", "2", "3", "4", "5", "6"]); 
    println!("status: {}", "ok");
    std::process::ExitCode::SUCCESS
}
