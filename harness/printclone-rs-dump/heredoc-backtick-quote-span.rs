fn __sh_atoi(s: &str) -> i64 {
    let t = s.trim();
    if let Some(h) = t.strip_prefix("0x").or_else(|| t.strip_prefix("0X")) {
        return i64::from_str_radix(h, 16).unwrap_or(0);
    }
    t.parse::<i64>().unwrap_or(0)
}

fn __sh_split_words(s: &str) -> Vec<String> {
    s.split(|c: char| c == ' ' || c == '\t' || c == '\n').filter(|w| !w.is_empty()).map(str::to_string).collect()
}

fn main() -> std::process::ExitCode {
    let _ = '__b:{let mut c=std::process::Command::new(["cat"][0]);
        c.args(&["cat"][1..]);
        match std::fs::File::create("x.py"){Ok(f)=>{c.stdout(std::process::Stdio::from(f));
        },Err(_)=>break '__b 1
        }c.stdin(std::process::Stdio::piped());
        let Ok(mut ch)=c.spawn()else{break '__b 127
        };
        if let Some(d)=Some("import re\nfunc_match = re.search(r'`([^`]+)`', line)\nif x == '\\'': pass\n".as_bytes()){let _=std::io::Write::write_all(&mut ch.stdin.take().unwrap(),d);
        }ch.wait().map_or(1,|s|s.code().unwrap_or(1))
        };
    print!("wrote {} bytes to {}\n", __sh_atoi(&__sh_split_words(&'b:{let mut c=std::process::Command::new(["wc", "-c"][0]);
        c.args(&["wc", "-c"][1..]);
        c.stdout(std::process::Stdio::piped());
        match std::fs::File::open("x.py"){Ok(f)=>{c.stdin(std::process::Stdio::from(f));
        },Err(_)=>break 'b String::new()
        }let Ok(mut ch)=c.spawn()else{break 'b String::new()
        };
        ch.wait_with_output().map(|o|String::from_utf8_lossy(&o.stdout).trim_end_matches('\n').to_string()).unwrap_or_default()
        }).join(" ")), "x.py");
    std::process::ExitCode::SUCCESS
}
