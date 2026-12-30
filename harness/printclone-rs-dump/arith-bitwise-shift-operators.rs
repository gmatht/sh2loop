fn main() -> std::process::ExitCode {
    println!("{}", ((5i64 + 3i64) & 12i64));
    println!("{}", (1i64 << 4i64));
    println!("{}", (32i64 >> 2i64));
    println!("{}", (7i64 | 8i64));
    println!("{}", (12i64 ^ 5i64));
    println!("{}", (!0));
    std::process::ExitCode::SUCCESS
}
