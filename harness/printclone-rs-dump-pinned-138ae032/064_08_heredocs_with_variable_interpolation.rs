fn main() -> std::process::ExitCode {
    let _ = '__b:{let mut c=std::process::Command::new(["cat"][0]);
        c.args(&["cat"][1..]);
        match std::fs::File::create("config.txt"){Ok(f)=>{c.stdout(std::process::Stdio::from(f));
        },Err(_)=>break '__b 1
        }c.stdin(std::process::Stdio::piped());
        let Ok(mut ch)=c.spawn()else{break '__b 127
        };
        if let Some(d)=Some("User: $USER\nHost: ${HOSTNAME:-localhost}\nPath: $PWD\n".as_bytes()){let _=std::io::Write::write_all(&mut ch.stdin.take().unwrap(),d);
        }ch.wait().map_or(1,|s|s.code().unwrap_or(1))
        };
    print!("Config file created\n");
    std::process::ExitCode::SUCCESS
}
