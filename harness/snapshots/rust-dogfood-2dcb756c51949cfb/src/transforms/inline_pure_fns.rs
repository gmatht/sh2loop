//! inline-pure-fns — inline pure, non-recursive LEAF functions at their
//! `fnCall` sites (stalled estree-20260813-182431-inline-pure-fns,
//! converted to a marketplace offer).
//!
//! name: inline-pure-fns
//! depends: []
//! prereqs: []
//! invariant: ONLY single-expression pure-leaf functions are inlined
//!   (body is one IrStmt::Expr of getVar/setVar/arith/arrayIndex — the
//!   get_cell → map_get chain class; ~1500–2300 sh2.fnCall dispatches per
//!   frame on MIMEcroft). The positional reads (getVar("N")) substitute
//!   the call's Nth arg; calls with IMPURE args (capture/exec/…) refuse.
//!   Every other function (multi-stmt, If, recursion, subprocess) is left
//!   untouched — refuse > guess. Pure leaves have no process/redirect/
//!   subshell, so inlining is behaviourally identical.
//! scope: [estree] (the sh2.* fnCall dispatch; other backends may adopt)
//! updates: inline-pure-fns (v1 in done/ had Array-shape compile errors — this re-offer fixes them)

use crate::ir::{IrExpr, IrStmt, InterpPart};

/// Pure = no capture/exec/process/pipeline — store/arith reads+writes only.
fn expr_pure(e: &IrExpr) -> bool {
    match e {
        IrExpr::Str(_, _) | IrExpr::Int(_) | IrExpr::Bool(_) | IrExpr::Var(_, _) => true,
        IrExpr::Call { func, args } => match func.as_str() {
            "getVar" | "setVar" | "arith" | "arithEval" | "arrayIndex" | "arraySet" | "assign" => {
                args.iter().all(expr_pure)
            }
            _ => false,
        },
        IrExpr::BinOp { lhs, op, rhs } => {
            let _ = op;
            expr_pure(lhs) && expr_pure(rhs)
        }
        IrExpr::Array(elems) => elems.iter().all(expr_pure),
        IrExpr::Interpolate(parts) => parts.iter().all(|p| match p {
            InterpPart::Lit(_) => true,
            InterpPart::Expr(x) => expr_pure(x),
        }),
        _ => false,
    }
}

/// A single-expression pure leaf: `IrStmt::Expr(pure)`.
fn leaf_value(s: &IrStmt) -> Option<&IrExpr> {
    match s {
        IrStmt::Expr(e) if expr_pure(e) => Some(e),
        _ => None,
    }
}

/// Substitute the function's positional reads (getVar("N")) with the call's
/// Nth arg; recurse into every other expression shape unchanged.
fn subst(e: &IrExpr, args: &[IrExpr]) -> IrExpr {
    match e {
        IrExpr::Call { func, args: a } => {
            if func == "getVar" {
                if let Some(IrExpr::Str(n, _)) = a.first() {
                    if let Ok(idx) = n.parse::<usize>() {
                        if idx >= 1 && idx <= args.len() {
                            return args[idx - 1].clone();
                        }
                    }
                }
            }
            IrExpr::Call {
                func: func.clone(),
                args: a.iter().map(|x| subst(x, args)).collect(),
            }
        }
        IrExpr::BinOp { lhs, op, rhs } => IrExpr::BinOp {
            lhs: Box::new(subst(lhs, args)),
            op: op.clone(),
            rhs: Box::new(subst(rhs, args)),
        },
        IrExpr::Array(elems) => IrExpr::Array(elems.iter().map(|x| subst(x, args)).collect()),
        IrExpr::Interpolate(parts) => IrExpr::Interpolate(
            parts
                .iter()
                .map(|p| match p {
                    InterpPart::Lit(_) => p.clone(),
                    InterpPart::Expr(x) => InterpPart::Expr(Box::new(subst(x, args))),
                })
                .collect(),
        ),
        other => other.clone(),
    }
}

/// Rewrite one statement's fnCall sites: `fnCall("name", pure-args…)` where
/// `name` is a pure leaf → the substituted leaf expression.
fn rewrite_stmt(s: &IrStmt, leaves: &[(String, IrExpr)], changed: &mut bool) -> IrStmt {
    match s {
        IrStmt::Expr(e) => IrStmt::Expr(rewrite_expr(e, leaves, changed)),
        IrStmt::Assign { targets, expr, asm, .. } => IrStmt::Assign {
            targets: targets.clone(),
            expr: rewrite_expr(expr, leaves, changed),
            asm: asm.clone(),
        },
        IrStmt::If {
            cond,
            then,
            elsifs,
            else_,
        } => IrStmt::If {
            cond: rewrite_expr(cond, leaves, changed),
            then: then.iter().map(|x| rewrite_stmt(x, leaves, changed)).collect(),
            elsifs: elsifs
                .iter()
                .map(|(c, b)| {
                    (
                        rewrite_expr(c, leaves, changed),
                        b.iter().map(|x| rewrite_stmt(x, leaves, changed)).collect(),
                    )
                })
                .collect(),
            else_: else_
                .iter()
                .map(|x| rewrite_stmt(x, leaves, changed))
                .collect(),
        },
        other => other.clone(),
    }
}

fn rewrite_expr(e: &IrExpr, leaves: &[(String, IrExpr)], changed: &mut bool) -> IrExpr {
    match e {
        IrExpr::Call { func, args } if func == "fnCall" => {
            if let Some(IrExpr::Str(name, _)) = args.first() {
                let call_args = &args[1..];
                if call_args.iter().all(expr_pure) {
                    if let Some((_, body)) = leaves.iter().find(|(n, _)| n == name) {
                        *changed = true;
                        return subst(body, call_args);
                    }
                }
            }
            IrExpr::Call {
                func: func.clone(),
                args: args.iter().map(|x| rewrite_expr(x, leaves, changed)).collect(),
            }
        }
        IrExpr::Call { func, args } => IrExpr::Call {
            func: func.clone(),
            args: args.iter().map(|x| rewrite_expr(x, leaves, changed)).collect(),
        },
        IrExpr::BinOp { lhs, op, rhs } => IrExpr::BinOp {
            lhs: Box::new(rewrite_expr(lhs, leaves, changed)),
            op: op.clone(),
            rhs: Box::new(rewrite_expr(rhs, leaves, changed)),
        },
        IrExpr::Array(elems) => IrExpr::Array(elems.iter().map(|x| rewrite_expr(x, leaves, changed)).collect()),
        IrExpr::Interpolate(parts) => IrExpr::Interpolate(
            parts
                .iter()
                .map(|p| match p {
                    InterpPart::Lit(_) => p.clone(),
                    InterpPart::Expr(x) => {
                        InterpPart::Expr(Box::new(rewrite_expr(x, leaves, changed)))
                    }
                })
                .collect(),
        ),
        other => other.clone(),
    }
}

/// The transform entry (the §11 offer contract): returns true when any
/// call was inlined.
pub fn inline_pure_fns(stmts: &mut Vec<IrStmt>) -> bool {
    let mut leaves: Vec<(String, IrExpr)> = Vec::new();
    for s in stmts.iter() {
        if let IrStmt::Function { name, body, .. } = s {
            if body.len() == 1 {
                if let Some(v) = leaf_value(&body[0]) {
                    leaves.push((name.clone(), v.clone()));
                }
            }
        }
    }
    if leaves.is_empty() {
        return false;
    }
    let mut changed = false;
    let rewritten: Vec<IrStmt> = stmts
        .iter()
        .map(|s| rewrite_stmt(s, &leaves, &mut changed))
        .collect();
    *stmts = rewritten;
    changed
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::ir::StrStyle;

    fn def(name: &str, body: IrExpr) -> IrStmt {
        IrStmt::Function {
            name: name.to_string(),
            params: Vec::new(),
            body: vec![IrStmt::Expr(body)],
            named_blocks: Vec::new(),
        }
    }

    fn assign(name: &str, e: IrExpr) -> IrStmt {
        IrStmt::Assign {
            targets: vec![crate::ir::AssignTarget {
                var: name.to_string(),
                sigil: None,
                indices: Vec::new(),
            }],
            expr: e,
            asm: None,
        }
    }

    /// `fnCall("name", args…)` — the call site the pass rewrites.
    fn call(name: &str, args: Vec<IrExpr>) -> IrExpr {
        let mut all = vec![IrExpr::Str(name.to_string(), StrStyle::DoubleQuoted)];
        all.extend(args);
        IrExpr::Call {
            func: "fnCall".to_string(),
            args: all,
        }
    }

    /// The positional read `getVar("N")` (1-based, as the source sees it).
    fn get(i: &str) -> IrExpr {
        IrExpr::Call {
            func: "getVar".to_string(),
            args: vec![IrExpr::Str(i.to_string(), StrStyle::DoubleQuoted)],
        }
    }

    fn add(a: IrExpr, b: IrExpr) -> IrExpr {
        IrExpr::BinOp {
            lhs: Box::new(a),
            op: crate::ir::BinOpKind::Add,
            rhs: Box::new(b),
        }
    }

    fn impure_call() -> IrExpr {
        IrExpr::Call {
            func: "exec".to_string(),
            args: Vec::new(),
        }
    }

    fn expr_of(st: &IrStmt) -> &IrExpr {
        match st {
            IrStmt::Assign { expr, .. } => expr,
            other => panic!("expected an assignment, got {other:?}"),
        }
    }

    /// The purity gate: a pure leaf (an arithmetic tree over literals and
    /// reads) is collected and inlined; an impure leaf is not; and a pure
    /// leaf called with an impure argument is left alone (the argument gate).
    /// This is `pure`'s three conjuncts in the model.
    #[test]
    fn a_pure_leaf_inlines_and_an_impure_one_does_not() {
        assert!(expr_pure(&add(IrExpr::Int(1), IrExpr::Var("x".into(), None))));
        assert!(!expr_pure(&impure_call()));
        assert!(!expr_pure(&add(impure_call(), IrExpr::Int(1))));

        let mut p = vec![
            def("plus", add(get("1"), get("2"))),
            assign("x", call("plus", vec![IrExpr::Int(1), IrExpr::Int(2)])),
        ];
        assert!(inline_pure_fns(&mut p), "a pure leaf must inline");
        assert_eq!(expr_of(&p[1]), &add(IrExpr::Int(1), IrExpr::Int(2)));

        let mut q = vec![def("impure", impure_call()), assign("y", call("impure", vec![]))];
        assert!(!inline_pure_fns(&mut q), "an impure leaf must never be inlined");

        let mut r = vec![
            def("id", get("1")),
            assign("z", call("id", vec![impure_call()])),
        ];
        assert!(!inline_pure_fns(&mut r), "an impure argument must keep the call");
    }

    /// Positional reads: `getVar("1")` is the call's first argument,
    /// `getVar("2")` the second, and a read past the arguments stays a call
    /// (the model's `Param(1)`/`Param(9)` cases).
    #[test]
    fn positional_reads_substitute_the_matching_argument() {
        let mut p = vec![
            def("pair", add(get("1"), get("2"))),
            assign("x", call("pair", vec![IrExpr::Int(11), IrExpr::Int(22)])),
        ];
        assert!(inline_pure_fns(&mut p));
        assert_eq!(expr_of(&p[1]), &add(IrExpr::Int(11), IrExpr::Int(22)));

        let mut q = vec![
            def("third", get("3")),
            assign("y", call("third", vec![IrExpr::Int(1)])),
        ];
        assert!(inline_pure_fns(&mut q));
        assert_eq!(
            expr_of(&q[1]),
            &get("3"),
            "an out-of-range positional read must stay a call"
        );
    }

    /// A body with no positional reads inlines to itself: the constant is the
    /// whole result, whatever pure arguments the call passes.
    #[test]
    fn a_body_without_positional_reads_keeps_its_constant() {
        let mut p = vec![
            def("three", IrExpr::Int(3)),
            assign("x", call("three", vec![IrExpr::Int(9)])),
        ];
        assert!(inline_pure_fns(&mut p));
        assert_eq!(expr_of(&p[1]), &IrExpr::Int(3));
    }

    /// No leaf definitions: the pass reports false and the IR is unchanged.
    #[test]
    fn no_pure_leaf_reports_false() {
        let mut p = vec![
            def("impure", impure_call()),
            assign("x", call("impure", vec![])),
        ];
        let before = format!("{p:?}");
        assert!(!inline_pure_fns(&mut p));
        assert_eq!(format!("{p:?}"), before);
    }

    /// The single-statement guard: a two-statement body is not a leaf.
    /// Inlining it would keep only its first statement and drop the rest.
    #[test]
    fn a_multi_statement_body_is_not_a_leaf() {
        let mut f = def("two", IrExpr::Int(1));
        if let IrStmt::Function { body, .. } = &mut f {
            body.push(IrStmt::Output {
                value: IrExpr::Var("z".to_string(), None),
                newline: true,
                target: None,
            });
        }
        let mut p = vec![f, assign("x", call("two", vec![]))];
        let before = format!("{p:?}");
        assert!(!inline_pure_fns(&mut p), "a multi-statement body must not inline");
        assert_eq!(format!("{p:?}"), before);
    }

    /// The call-site tag: only a `fnCall` node is a call site. A `getVar`
    /// whose argument happens to spell a leaf name is a plain read.
    #[test]
    fn a_non_fncall_node_is_not_a_call_site() {
        let mut p = vec![def("plus", add(get("1"), get("2"))), assign("x", get("plus"))];
        let before = format!("{p:?}");
        assert!(!inline_pure_fns(&mut p), "a getVar is not a call site");
        assert_eq!(format!("{p:?}"), before);
    }

    /// Only a defined leaf name inlines: a `fnCall` to an unknown function is
    /// left alone, and the pass reports false because nothing changed.
    #[test]
    fn a_call_to_an_undefined_name_is_left_alone() {
        let mut p = vec![
            def("plus", add(get("1"), get("2"))),
            assign("x", call("other", vec![IrExpr::Int(1)])),
        ];
        let before = format!("{p:?}");
        assert!(!inline_pure_fns(&mut p), "an undefined name must not inline");
        assert_eq!(format!("{p:?}"), before);
    }

    /// Positional reads are 1-based. Position 0 (`$0`, the script name) and a
    /// non-numeric read are not parameters, so both stay reads.
    #[test]
    fn reads_that_are_not_positions_stay_calls() {
        let mut p = vec![
            def("zero", get("0")),
            assign("x", call("zero", vec![IrExpr::Int(9)])),
        ];
        assert!(inline_pure_fns(&mut p));
        assert_eq!(expr_of(&p[1]), &get("0"), "position 0 must not substitute");

        let mut q = vec![
            def("named", get("s")),
            assign("x", call("named", vec![IrExpr::Int(9)])),
        ];
        assert!(inline_pure_fns(&mut q));
        assert_eq!(expr_of(&q[1]), &get("s"), "a non-numeric read must not substitute");
    }

    /// Substitution reaches every expression shape, not only the top level:
    /// a nested call argument, an array element and an interpolation part.
    #[test]
    fn substitution_reaches_nested_shapes() {
        let mut p = vec![
            def(
                "setone",
                IrExpr::Call {
                    func: "setVar".to_string(),
                    args: vec![
                        IrExpr::Str("v".to_string(), StrStyle::DoubleQuoted),
                        get("1"),
                    ],
                },
            ),
            assign("x", call("setone", vec![IrExpr::Int(7)])),
        ];
        assert!(inline_pure_fns(&mut p));
        assert_eq!(
            expr_of(&p[1]),
            &IrExpr::Call {
                func: "setVar".to_string(),
                args: vec![
                    IrExpr::Str("v".to_string(), StrStyle::DoubleQuoted),
                    IrExpr::Int(7),
                ],
            },
            "a read inside a nested call must substitute"
        );

        let mut p = vec![
            def("arr", IrExpr::Array(vec![get("1"), IrExpr::Int(2)])),
            assign("x", call("arr", vec![IrExpr::Int(5)])),
        ];
        assert!(inline_pure_fns(&mut p));
        assert_eq!(
            expr_of(&p[1]),
            &IrExpr::Array(vec![IrExpr::Int(5), IrExpr::Int(2)]),
            "a read inside an array literal must substitute"
        );

        let mut p = vec![
            def(
                "interp",
                IrExpr::Interpolate(vec![
                    InterpPart::Lit("a".to_string()),
                    InterpPart::Expr(Box::new(get("1"))),
                ]),
            ),
            assign("x", call("interp", vec![IrExpr::Int(5)])),
        ];
        assert!(inline_pure_fns(&mut p));
        assert_eq!(
            expr_of(&p[1]),
            &IrExpr::Interpolate(vec![
                InterpPart::Lit("a".to_string()),
                InterpPart::Expr(Box::new(IrExpr::Int(5))),
            ]),
            "a read inside an interpolation must substitute"
        );
    }

    /// The rewrite walks into every branch of an `If` and into the arguments
    /// of an ordinary call, not only into a top-level statement.
    #[test]
    fn nested_call_sites_are_rewritten() {
        let mut p = vec![
            def("plus", add(get("1"), get("2"))),
            IrStmt::If {
                cond: IrExpr::Var("c".to_string(), None),
                then: vec![assign("x", call("plus", vec![IrExpr::Int(1), IrExpr::Int(2)]))],
                elsifs: vec![(
                    IrExpr::Var("d".to_string(), None),
                    vec![assign("y", call("plus", vec![IrExpr::Int(3), IrExpr::Int(4)]))],
                )],
                else_: vec![assign("z", call("plus", vec![IrExpr::Int(5), IrExpr::Int(6)]))],
            },
            assign(
                "w",
                IrExpr::Call {
                    func: "echo".to_string(),
                    args: vec![call("plus", vec![IrExpr::Int(7), IrExpr::Int(8)])],
                },
            ),
        ];
        assert!(inline_pure_fns(&mut p));
        match &p[1] {
            IrStmt::If { then, elsifs, else_, .. } => {
                assert_eq!(
                    expr_of(&then[0]),
                    &add(IrExpr::Int(1), IrExpr::Int(2)),
                    "a call in the then-branch must inline"
                );
                assert_eq!(
                    expr_of(&elsifs[0].1[0]),
                    &add(IrExpr::Int(3), IrExpr::Int(4)),
                    "a call in an elsif-branch must inline"
                );
                assert_eq!(
                    expr_of(&else_[0]),
                    &add(IrExpr::Int(5), IrExpr::Int(6)),
                    "a call in the else-branch must inline"
                );
            }
            other => panic!("expected an If, got {other:?}"),
        }
        match &p[2] {
            IrStmt::Assign { expr, .. } => match expr {
                IrExpr::Call { args, .. } => assert_eq!(
                    args[0],
                    add(IrExpr::Int(7), IrExpr::Int(8)),
                    "a call in another call's argument must inline"
                ),
                other => panic!("expected a call, got {other:?}"),
            },
            other => panic!("expected an assignment, got {other:?}"),
        }
    }
}
