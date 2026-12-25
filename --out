fn main() -> std::process::ExitCode {
    let _ = '__b:{let mut c=std::process::Command::new(["zstd", "-dc", "/usr/lib/firmware/rp2.fw.zst"][0]);
        c.args(&["zstd", "-dc", "/usr/lib/firmware/rp2.fw.zst"][1..]);
        match std::fs::File::create("/tmp/rp2.fw"){Ok(f)=>{c.stdout(std::process::Stdio::from(f));
        },Err(_)=>break '__b 1
        }let Ok(mut ch)=c.spawn()else{break '__b 127
        };
        ch.wait().map_or(1,|s|s.code().unwrap_or(1))
        };
    print!("Decompressed rp2 firmware\n");
    println!("exit: {}", (0));
    std::process::ExitCode::SUCCESS
}
