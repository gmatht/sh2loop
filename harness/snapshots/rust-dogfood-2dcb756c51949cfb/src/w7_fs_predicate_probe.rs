//! Diagnostic probe for the M6b fs-predicate seam.
//! Adds NO assertions; it prints the real stored `TestExpression.expression`
//! string, the `test_tokens` output/count, and the `test_render` Some/None for
//! the literal `[ -nt /a/b ]` / `[ -ot /a/b ]` / `[ -ef /a/b ]` body forms and
//! two comparative shapes, plus whether the full render emits `__sh_bash(`.

use std::fmt::Write;

fn main() {
    probe_binary(&[(" -nt ", "/a/b"), (" -ot ", "/a/b"), (" -ef ", "/a/b")]);
    probe_binary(&[(" -nt ", "/a /b"), (" -ot ", "/a /b"), (" -ef ", "/a /b")]);
    probe_binary_dbl(&[" -nt ", "/a/b"]);
    probe_binary_dbl(&[" -ot ", "/a/b"]);
    probe_binary_dbl(&[" -ef ", "/a/b"]);
}

fn probe_binary(forms: &[(&str, &str)]) {
    for (op, lhs) in forms {
        let rhs = "/a/b";
        let src = format!(
            "if [ {op} {lhs} {rhs} ]; then echo newer; else echo not_newer; fi\n"
        );
        probe_one(&src);
    }
}

fn probe_binary_dbl(forms: &[&str]) {
    for op in forms {
        let lhs = "/a/b";
        let rhs = "/a/b";
        let src = format!("if [[ {op} {lhs} {rhs} ]]; then echo newer; else echo not_newer; fi\n");
        probe_one(&src);
    }
}

fn probe_one(src: &str) {
    let cmds = crate::Parser::new(src).parse().expect("parse");
    let prog = crate::shir::ast_to_ir(&cmds);
    let py = crate::python_backend::shir_to_python(&prog);

    let te = cmds.iter().find_map(|c| match c {
        crate::ast::Command::TestExpression(t) => Some(t.expression.clone()),
        _ => None,
    });
    let te_str = te.as_deref().unwrap_or("(no TestExpression found)");

    let toks = crate::python_backend::Render::test_tokens(te_str);
    let render = {
        let mut r = crate::python_backend::Render::default();
        r.test_render(te_str, false)
    };

    let mut out = String::new();
    writeln!(
        out,
        "=== probe one source ===\n{}\n--- stored TestExpression.expression ---\n{}\n--- test_tokens ---\n{:?}  (count={})\n--- test_render ---\n{}\n--- shir_to_python contains __sh_bash( ---\n{}\n",
        src,
        te_str,
        toks,
        toks.len(),
        match render {
            Some(r) => format!("Some({})", r),
            None => "None".to_string(),
        },
        py.contains("__sh_bash("),
    );
    print!("{}", out);
}
