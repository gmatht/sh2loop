// Game frontend stub: the real game entry is play.sh. This binary exists so the
// crate has a `game` target for CI/lint parity; it is not the default path.
fn main() {
    eprintln!("bash-O4: game binary is not the main entry; use play.sh");
    std::process::exit(1);
}
