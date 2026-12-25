fn main() -> std::process::ExitCode {
    print!("== Escape sequences ==\n");
    print!("bell\x07\n");
    print!("backspace\x08\n");
    print!("formfeed\x0c\n");
    print!("newline\n\n");
    print!("carriage\rreturn\n");
    print!("tab\tseparated\n");
    print!("vertical\x0btab\n");
    std::process::ExitCode::SUCCESS
}
