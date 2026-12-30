//! Executable twin of `proofs/verus/shir_native_quoting.rs`.
//!
//! Transcribed from the MODEL's `needs`/`key`/`dec`/`quote`/`unquote` for all
//! five modes — Perl, Tr, Capture, Echo, Bre — not from
//! `transforms/shir_native_stmt.rs`. The oracle compares this twin with the
//! live transform, so a copy of the source would pass by construction.
//!
//! `unquote` is the model's independent parser over `dec` (it never consults
//! `needs`/`key`). `--selfcheck` runs the model's law on every input:
//!   every mode:  unquote(quote(s)) == Some(s)
//! A violation is printed as `MODEL FAILURE` and exits 2, so a corpus line
//! that breaks the model is reported as a model failure, not a source diff.
//!
//!   twin --mode <perl|tr|capture|echo|bre> [--selfcheck]
//! stdin:  one hex-encoded UTF-8 string per line.
//! stdout: one hex-encoded result per line, or `REFUSED` for a decode mode
//!         whose parser rejects the input.
//! Exit: 0 ok; 2 model-law failure.

use std::io::{self, BufRead, Write};

#[derive(Clone, Copy, Debug, PartialEq)]
enum Mode {
    Perl,
    Tr,
    Capture,
    Echo,
    Bre,
}

fn parse_mode(s: &str) -> Option<Mode> {
    match s {
        "perl" => Some(Mode::Perl),
        "tr" => Some(Mode::Tr),
        "capture" => Some(Mode::Capture),
        "echo" => Some(Mode::Echo),
        "bre" => Some(Mode::Bre),
        _ => None,
    }
}

fn is_decode(m: Mode) -> bool {
    matches!(m, Mode::Capture | Mode::Echo)
}

fn needs(m: Mode, c: char) -> bool {
    match m {
        Mode::Perl => matches!(c, '"' | '\\' | '$' | '@' | '\n' | '\t' | '\r'),
        Mode::Tr => matches!(c, '\n' | '\t' | '\r' | '\x0c' | '\0' | '\\'),
        Mode::Capture => matches!(c, '\n' | '\t' | '\r' | '\\'),
        Mode::Echo => matches!(
            c,
            '\x07' | '\x08' | '\x0c' | '\n' | '\r' | '\t' | '\x0b' | '\0' | '\\'
        ),
        Mode::Bre => matches!(
            c,
            '\\' | '.' | '+' | '*' | '?' | '(' | ')' | '[' | ']' | '{' | '}' | '^' | '$' | '|'
        ),
    }
}

fn key(m: Mode, c: char) -> char {
    match m {
        Mode::Perl => match c {
            '\n' => 'n',
            '\t' => 't',
            '\r' => 'r',
            c => c,
        },
        Mode::Tr => match c {
            '\n' => 'n',
            '\t' => 't',
            '\r' => 'r',
            '\x0c' => 'f',
            '\0' => '0',
            _ => '\\',
        },
        Mode::Capture => match c {
            '\n' => 'n',
            '\t' => 't',
            '\r' => 'r',
            _ => '\\',
        },
        Mode::Echo => match c {
            '\x07' => 'a',
            '\x08' => 'b',
            '\x0c' => 'f',
            '\n' => 'n',
            '\r' => 'r',
            '\t' => 't',
            '\x0b' => 'v',
            '\0' => '0',
            _ => '\\',
        },
        Mode::Bre => c,
    }
}

fn dec(m: Mode, k: char) -> Option<char> {
    match m {
        Mode::Perl => match k {
            'n' => Some('\n'),
            't' => Some('\t'),
            'r' => Some('\r'),
            '"' => Some('"'),
            '\\' => Some('\\'),
            '$' => Some('$'),
            '@' => Some('@'),
            _ => None,
        },
        Mode::Tr => match k {
            'n' => Some('\n'),
            't' => Some('\t'),
            'r' => Some('\r'),
            'f' => Some('\x0c'),
            '0' => Some('\0'),
            '\\' => Some('\\'),
            _ => None,
        },
        Mode::Capture => match k {
            'n' => Some('\n'),
            't' => Some('\t'),
            'r' => Some('\r'),
            '\\' => Some('\\'),
            _ => None,
        },
        Mode::Echo => match k {
            'a' => Some('\x07'),
            'b' => Some('\x08'),
            'f' => Some('\x0c'),
            'n' => Some('\n'),
            'r' => Some('\r'),
            't' => Some('\t'),
            'v' => Some('\x0b'),
            '0' => Some('\0'),
            '\\' => Some('\\'),
            _ => None,
        },
        Mode::Bre => Some(k),
    }
}

/// The model's encoder: `\` + key when needs, the literal otherwise.
fn quote(m: Mode, s: &str) -> String {
    let mut out = String::new();
    for c in s.chars() {
        if needs(m, c) {
            out.push('\\');
            out.push(key(m, c));
        } else {
            out.push(c);
        }
    }
    out
}

/// The model's parser: refuses an unknown escape where `dec` says None.
fn unquote(m: Mode, s: &str) -> Option<String> {
    let mut out = String::new();
    let mut it = s.chars();
    while let Some(c) = it.next() {
        if c == '\\' {
            let k = it.next()?;
            out.push(dec(m, k)?);
        } else {
            out.push(c);
        }
    }
    Some(out)
}

fn hex_decode(s: &str) -> Option<Vec<u8>> {
    if s.len() % 2 != 0 {
        return None;
    }
    let b = s.as_bytes();
    let nyb = |c: u8| -> Option<u8> {
        match c {
            b'0'..=b'9' => Some(c - b'0'),
            b'a'..=b'f' => Some(c - b'a' + 10),
            b'A'..=b'F' => Some(c - b'A' + 10),
            _ => None,
        }
    };
    let mut v = Vec::with_capacity(s.len() / 2);
    let mut i = 0;
    while i < b.len() {
        v.push(nyb(b[i])? << 4 | nyb(b[i + 1])?);
        i += 2;
    }
    Some(v)
}

fn hex_encode(b: &[u8]) -> String {
    let mut s = String::with_capacity(b.len() * 2);
    for x in b {
        s.push_str(&format!("{x:02x}"));
    }
    s
}

fn main() {
    let mut mode = None;
    let mut selfcheck = false;
    let mut args = std::env::args().skip(1);
    while let Some(a) = args.next() {
        match a.as_str() {
            "--mode" => mode = args.next().as_deref().and_then(parse_mode),
            "--selfcheck" => selfcheck = true,
            other => {
                eprintln!("twin: unknown argument {other:?}");
                std::process::exit(64);
            }
        }
    }
    let Some(m) = mode else {
        eprintln!("twin: --mode <perl|tr|capture|echo|bre> is required");
        std::process::exit(64);
    };

    let stdin = io::stdin();
    let stdout = io::stdout();
    let mut out = io::BufWriter::new(stdout.lock());
    for line in stdin.lock().lines() {
        let line = line.expect("stdin line");
        let line = line.trim();
        let bytes = hex_decode(line).expect("hex input");
        let s = String::from_utf8(bytes).expect("utf8 input");
        let result = if is_decode(m) {
            unquote(m, &s)
        } else {
            Some(quote(m, &s))
        };
        if selfcheck {
            // The model's law is stated on the ENCODER's output:
            //     unquote(quote(s)) == Some(s)
            // It holds for every input, for encode and decode modes alike. (A
            // decode mode's own input need not be canonical text — that is why
            // it can refuse — so the law must be checked on quote(s), not on
            // whatever the decoder returned for s.)
            let ok = unquote(m, &quote(m, &s)).as_deref() == Some(s.as_str());
            if !ok {
                eprintln!("MODEL FAILURE mode={m:?} input={s:?} result={result:?}");
                std::process::exit(2);
            }
        }
        match result {
            Some(v) => writeln!(out, "{}", hex_encode(v.as_bytes())).expect("stdout"),
            None => writeln!(out, "REFUSED").expect("stdout"),
        }
    }
}
