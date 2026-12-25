//! cat / cat -n FILE → ForEachLine streaming loop.
//!
//! `cat FILE` is a per-line copy and `cat -n FILE` a numbered one — both
//! are O(1)-memory readline loops (docs shir-primitives.md §ForEachLine),
//! not whole-file slurps or fork/exec. Lowering them to the generic
//! ForEachLine node lets EVERY backend render them natively (perl
//! while(<$fh>), JS eachLine, C getline, Go bufio.Scanner, Zig reader,
//! py file-iterator) instead of spawning the external binary.
//!
//! Lifted shapes (conservative — anything else keeps the exec):
//!
//!   • `cat F1 [F2 …]`        — every operand a static string path
//!   • `cat -n F1 [F2 …]`     — bash/GNU numbering: "%6d\t%s" per line
//!
//! Numbered bodies use only GENERIC IR: an arith counter increment plus
//! an exec("printf", …) output (every backend lowers printf natively).
//! Multiple files chain their ForEachLine blocks sequentially, exactly
//! bash's concatenate-in-order semantics. STATEMENT-position only:
//! `v=$(cat -n F)` captures keep their exec (value-channel consumers).

use crate::ir::{IrExpr, IrStmt};
use crate::shir_nodes::ForEachLine;
thread_local! {
    /// PER-RENDER scratch numbering. A process-global counter made the same
    /// script render `__cat_line1` the first time and `__cat_line2` the next,
    /// and let two threads race for the number: a render's text must depend
    /// only on its input.
    static SEQ: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

/// Reset the scratch numbering for a new render (both render entry points
/// call this before any transform runs).
pub fn reset_seq() {
    SEQ.with(|c| c.set(0));
}

fn next_seq() -> usize {
    SEQ.with(|c| {
        let n = c.get() + 1;
        c.set(n);
        n
    })
}

pub fn transform(stmts: &mut Vec<IrStmt>) -> bool {
    let mut changed = false;
    for st in stmts.iter_mut() {
        changed |= lift_stmt(st);
    }
    changed
}

fn lift_stmt(st: &mut IrStmt) -> bool {
    // statement-position cat: replace the WHOLE statement (the Ext/Block
    // is itself a statement — expr-position mutation cannot express it)
    if let IrStmt::Expr(e) = st {
        if let IrExpr::Call { func, args } = e {
            if (func == "exec" || func == "builtin")
                && matches!(args.as_slice(), [IrExpr::Str(c, _), IrExpr::Array(_)] if c == "cat")
            {
                if let Some(repl) = build_cat_replacement(args) {
                    *st = repl;
                    return true;
                }
            }
        }
        return false;
    }
    match st {
        IrStmt::Block(b)
        | IrStmt::Function { body: b, .. }
        | IrStmt::While { body: b, .. }
        | IrStmt::For { body: b, .. } => transform(b),
        IrStmt::If { then: b, elsifs, else_, .. } => {
            let mut changed = transform(b);
            for (_, eb) in elsifs.iter_mut() {
                changed |= transform(eb);
            }
            changed |= transform(else_);
            changed
        }
        _ => false,
    }
}

fn build_cat_replacement(args: &[IrExpr]) -> Option<IrStmt> {
    let Some(IrExpr::Array(items)) = args.get(1) else {
        return None;
    };
    // parse: leading -n flag; every remaining operand a static path
    let mut numbered = false;
    let mut files: Vec<String> = Vec::new();
    for it in items.iter() {
        match it {
            IrExpr::Str(s, _) if s.starts_with('-') => {
                if s == "-n" && !numbered && files.is_empty() {
                    numbered = true;
                } else {
                    return None; // other flags / misplaced -n: keep exec
                }
            }
            IrExpr::Str(s, _) => files.push(s.clone()),
            _ => return None, // dynamic source: keep exec
        }
    }
    if files.is_empty() {
        return None; // bare `cat` reads stdin: keep exec
    }
    // A plain `cat FILE` is a BYTE copy, and the by-line loop below is exact
    // only for a newline-terminated valid-UTF-8 file: `lines()` drops the
    // final newline (which the loop's output puts back) and silently drops
    // lines it cannot decode, so a file that does not end in `\n` gains one
    // and a binary file loses bytes. The Rust target therefore refuses the
    // PLAIN form and keeps the command — its backend's `cat` statement arm
    // reads `std::fs::read` bytes straight into the byte sink, which is
    // bash's output for every input. `cat -n` still lowers: the numbering IS
    // the transformation, and it has its own witnesses.
    if !numbered && matches!(crate::transforms::target().as_deref(), Some("rs" | "rust")) {
        return None;
    }

    let seq = next_seq();
    let line_var = format!("__cat_line{seq}");
    let num_var = format!("__cat_num{seq}");
    let mut blocks: Vec<IrStmt> = Vec::new();
    for file in &files {
        if numbered {
            // counter zero-init BEFORE the loop
            blocks.push(IrStmt::Assign {
                targets: vec![crate::ir::AssignTarget {
                    var: num_var.clone(),
                    sigil: None,
                    indices: Vec::new(),
                }],
                expr: IrExpr::Int(0),
                asm: None,
            });
        }
        let body = if numbered {
            vec![
                counter_incr(&num_var),
                printf_line(&line_var, &num_var),
            ]
        } else {
            vec![output_line(&line_var)]
        };
        blocks.push(IrStmt::Ext(Box::new(ForEachLine {
            source: IrExpr::Str(file.clone(), crate::ir::StrStyle::DoubleQuoted),
            var: line_var.clone(),
            limit: None,
            body,
        })));
    }
    Some(if blocks.len() == 1 {
        blocks.pop().unwrap()
    } else {
        IrStmt::Block(blocks)
    })
}

fn counter_incr(name: &str) -> IrStmt {
    IrStmt::Assign {
        targets: vec![crate::ir::AssignTarget {
            var: name.to_string(),
            sigil: None,
            indices: Vec::new(),
        }],
        expr: IrExpr::BinOp {
            op: crate::ir::BinOpKind::Add,
            lhs: Box::new(IrExpr::Var(name.to_string(), None)),
            rhs: Box::new(IrExpr::Int(1)),
        },
        asm: None,
    }
}

fn printf_line(line_var: &str, num_var: &str) -> IrStmt {
    IrStmt::Expr(IrExpr::Call {
        func: "exec".to_string(),
        args: vec![
            IrExpr::Str("printf".to_string(), crate::ir::StrStyle::DoubleQuoted),
            IrExpr::Array(vec![
                // GNU cat -n: "%6d\t%s\n"
                IrExpr::Str(
                    "%6d\\t%s\\n".to_string(),
                    crate::ir::StrStyle::DoubleQuoted,
                ),
                IrExpr::Var(num_var.to_string(), None),
                IrExpr::Var(line_var.to_string(), None),
            ]),
        ],
    })
}

fn output_line(line_var: &str) -> IrStmt {
    IrStmt::Output {
        value: IrExpr::Var(line_var.to_string(), None),
        newline: true,
        target: None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::ir::StrStyle;

    /// `exec "cat" [words…]` — the exact shape `lift_stmt` inspects.
    fn cat(words: &[&str]) -> Vec<IrStmt> {
        let argv: Vec<IrExpr> = words
            .iter()
            .map(|w| IrExpr::Str(w.to_string(), StrStyle::DoubleQuoted))
            .collect();
        vec![IrStmt::Expr(IrExpr::Call {
            func: "exec".to_string(),
            args: vec![
                IrExpr::Str("cat".to_string(), StrStyle::DoubleQuoted),
                IrExpr::Array(argv),
            ],
        })]
    }

    /// Run the transform with the target cleared, so the plain-`cat` refusal
    /// for the `rs` backend (a target-specific rule) does not decide the test.
    fn lifted(stmts: &mut Vec<IrStmt>) -> bool {
        crate::transforms::set_target(None);
        reset_seq();
        transform(stmts)
    }

    fn foreach_of(st: &IrStmt) -> &ForEachLine {
        match st {
            IrStmt::Ext(n) => n
                .as_any()
                .downcast_ref::<ForEachLine>()
                .expect("statement must be a ForEachLine node"),
            other => panic!("expected a ForEachLine statement, got {other:?}"),
        }
    }

    /// The ForEachLine nodes of a statement, descending the one Block level the
    /// numbered form adds for its counter init.
    fn loops(st: &IrStmt) -> Vec<&ForEachLine> {
        match st {
            IrStmt::Ext(n) => match n.as_any().downcast_ref::<ForEachLine>() {
                Some(x) => vec![x],
                None => Vec::new(),
            },
            IrStmt::Block(b) => b.iter().flat_map(loops).collect(),
            _ => Vec::new(),
        }
    }

    fn source_is(node: &ForEachLine, want: &str) {
        match &node.source {
            IrExpr::Str(s, _) => assert_eq!(s, want, "the loop must read the static path"),
            other => panic!("loop source is not a static string: {other:?}"),
        }
    }

    /// `cat a.txt`: one static path becomes a streaming loop whose body emits
    /// each line. This is the shape `pb::ArgE::Static` accepts in the model.
    #[test]
    fn a_static_path_becomes_a_streaming_loop() {
        let mut p = cat(&["a.txt"]);
        assert!(lifted(&mut p), "`cat a.txt` must lift");
        let node = foreach_of(&p[0]);
        source_is(node, "a.txt");
        assert_eq!(node.body.len(), 1, "a plain copy emits one statement per line");
        assert!(
            matches!(node.body[0], IrStmt::Output { newline: true, .. }),
            "the plain body must print the line, got {:?}",
            node.body[0]
        );
    }

    /// `cat -n a.txt`: the numbered form is a counter increment plus the
    /// GNU `"%6d\t%s\n"` printf per line.
    #[test]
    fn a_numbered_path_gets_the_printf_body() {
        let mut p = cat(&["-n", "a.txt"]);
        assert!(lifted(&mut p), "`cat -n a.txt` must lift");
        // the numbered form is a block: the counter is zeroed before the loop
        let IrStmt::Block(seq) = &p[0] else {
            panic!("numbered cat must be a counter init + loop, got {:?}", p[0]);
        };
        assert!(
            matches!(seq[0], IrStmt::Assign { expr: IrExpr::Int(0), .. }),
            "the counter must start at 0"
        );
        let node = foreach_of(&seq[1]);
        source_is(node, "a.txt");
        assert_eq!(node.body.len(), 2, "numbered body is increment + printf");
        assert!(
            matches!(node.body[0], IrStmt::Assign { .. }),
            "first body statement must increment the counter"
        );
        match &node.body[1] {
            IrStmt::Expr(IrExpr::Call { func, args }) => {
                assert_eq!(func, "exec");
                let IrExpr::Array(argv) = &args[1] else {
                    panic!("printf argv must be an array");
                };
                assert_eq!(argv.len(), 3, "printf takes format, number, line");
                match &argv[0] {
                    IrExpr::Str(fmt, _) => assert_eq!(fmt, "%6d\\t%s\\n"),
                    other => panic!("printf format is not a static string: {other:?}"),
                }
            }
            other => panic!("second body statement must be the printf, got {other:?}"),
        }
    }

    /// `cat -n -n a.txt`: the model's flag gate refuses a second `-n`
    /// (`parse_at(seq![DashN, DashN], 1, true, …) == None`).
    #[test]
    fn a_second_number_flag_is_refused() {
        let mut p = cat(&["-n", "-n", "a.txt"]);
        let before = format!("{p:?}");
        assert!(!lifted(&mut p), "`cat -n -n a.txt` must keep the exec");
        assert_eq!(format!("{p:?}"), before, "a refusal must not mutate the IR");
    }

    /// `cat -n a b`: two files chain two numbered loops in argument order —
    /// bash's concatenate-in-order numbering.
    #[test]
    fn numbered_files_chain_in_order() {
        let mut p = cat(&["-n", "a", "b"]);
        assert!(lifted(&mut p), "`cat -n a b` must lift");
        let IrStmt::Block(blocks) = &p[0] else {
            panic!("two files must become a block of loops, got {:?}", p[0]);
        };
        // init, loop a, init, loop b — one counter zeroing per file, in order
        assert_eq!(blocks.len(), 4, "two counter inits and two loops");
        for i in [0usize, 2] {
            assert!(
                matches!(blocks[i], IrStmt::Assign { expr: IrExpr::Int(0), .. }),
                "each file's counter starts at 0"
            );
        }
        let ls = loops(&p[0]);
        assert_eq!(ls.len(), 2, "one loop per file");
        source_is(ls[0], "a");
        source_is(ls[1], "b");
        for l in ls {
            assert_eq!(l.body.len(), 2, "both loops stay numbered");
        }
    }

    /// `cat a.txt -n`: `-n` after a file operand is a file name to bash, so
    /// the model refuses it (`parse_at(seq![Static, DashN], 1, false, …)`).
    #[test]
    fn a_flag_after_a_file_is_refused() {
        let mut p = cat(&["a.txt", "-n"]);
        let before = format!("{p:?}");
        assert!(!lifted(&mut p), "`cat a.txt -n` must keep the exec");
        assert_eq!(format!("{p:?}"), before, "a refusal must not mutate the IR");
    }
}
