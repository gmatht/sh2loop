use std::sync::Mutex;

static __SH_OUT: Mutex<Option<Vec<u8>>> = Mutex::new(None);

fn __sh_sink(b: &[u8]) {
    if let Some(o) = __SH_OUT.lock().unwrap().as_mut() { o.extend_from_slice(b); return; }
    let _ = std::io::Write::write_all(&mut std::io::stdout(), b);
}

fn __sh_native_grep0(fl:u32,pat:&str,file:&str,input:Option<&[u8]>)->(Vec<u8>,i32){
let d=match input{Some(b)=>b.to_vec(),None=>match std::fs::read(file){Ok(b)=>b,Err(e)=>{let s=e.to_string();eprint!("grep: {file}: {}\n",s.split(" (").next().unwrap());return(Vec::new(),2);}}};
let(o,p)=(fl&8192!=0,pat.as_bytes());let mut ls:Vec<&[u8]>=d.split(|&b|b==10).collect();if ls.last().is_some_and(|x|x.is_empty()){ls.pop();}
let(mut r,mut hit)=(Vec::new(),false);for l in &ls{if p.is_empty(){hit=true;if o{r.push(10);}else{r.extend_from_slice(l);r.push(10);}continue;}let mut j=0;while j+p.len()<=l.len(){if &l[j..j+p.len()]==p{hit=true;if o{r.extend_from_slice(p);r.push(10);j+=p.len();}else{r.extend_from_slice(l);r.push(10);break;}}else{j+=1;}}}
if d.contains(&0)&&hit{eprint!("grep: {}: binary file matches\n",if file.is_empty(){"(standard input)"}else{file});return(Vec::new(),0);}
(r,!hit as i32)
}

fn main() -> std::process::ExitCode {
    print!("Grep test:\n");
    let mut __sh_pbuf0: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("alpha beta gamma\n".as_bytes());
    __sh_pbuf0 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    let _ = { let __sh_nb = __sh_native_grep0(0, "beta", "", Some(&__sh_pbuf0)); __sh_sink(&__sh_nb.0); __sh_nb.1 }; 
    print!("---\n");
    let mut __sh_pbuf2: Vec<u8> = Vec::new();
    {
    let __sh_savedout = __SH_OUT.lock().unwrap().replace(Vec::new());
    __sh_sink("alpha beta gamma\n".as_bytes());
    __sh_pbuf2 = __SH_OUT.lock().unwrap().take().unwrap();
    *__SH_OUT.lock().unwrap() = __sh_savedout;
}
    let _ = { let __sh_nb = __sh_native_grep0(8192, "beta", "", Some(&__sh_pbuf2)); __sh_sink(&__sh_nb.0); __sh_nb.1 }; 
    print!("done\n");
    std::process::ExitCode::SUCCESS
}
