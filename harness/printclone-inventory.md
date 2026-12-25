# printClone inventory (generated)

## What this is
- Goal: inventory of print lines in `fn main` bodies that contain `.clone()` (census metric `printClone` context), with shape/postfix/arg context.
- Saved render dump used for this inventory: `/home/john/src/sh2loop/.git/gate-logs/rs_base` (548 rendered `.rs` files).
- Note: pinned `harness/rs-idiom-census.txt` reports `metric 81 printClone` for the current full corpus (559 renders) in that pinned state. This inventory is produced from the `rs_base` dump (different render set) and lists **198** printClone sites found there. Use it as a concrete pattern/sample inventory; the exact current 81 may differ in count/locations until re-enumerated from a fresh full current render dump.

## Scan method (summary)
- For each `.rs` in the dump, find `fn main` body (from `fn main` onward), scan lines matching `print!`/`println!`/`eprint!`/`eprintln!` that contain `.clone()`.
- Classification:
  - `with-form`: line contains `__SHV_<name>.with(` or `shv!(` followed by `.with(|` style closure read of a TLS cell in that pattern context (as detected by the scan script).
  - `bare .borrow().clone()`: line contains `.borrow().clone()`.
  - `other`: other `.clone()` forms in print lines (e.g. cloned locals/values).
- Postfix after `.clone()`: `none (clone is final before close)`, or noted tails like `.to_uppercase())`, `.to_lowercase())`, `.len()`, `.chars()`, or other small tails observed.
- “Sole/primary formatted arg” is a heuristic (looks for `println!("...", EXPR ...)` form).

## Counts (from rs_base dump: 198 sites)
### By shape
- `other (clone not from .borrow().clone() in that token form)`: 122
- `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)`: 76

### By postfix (observed)
- `none (clone is final before close)`: 184
- `other-tail: .to_uppercase());`: 2
- `other-tail: .to_lowercase());`: 2
- `other-tail: , y.clone());`: 1
- `other-tail: , j.clone());`: 1
- `other-tail: , sanitized.clone(), uppercase.clone());`: 1
- `other-tail: }; __sh_lines.sort_by(|__sh_left, __sh_r`: 4
- `.len()`: 1
- `.chars()`: 1
- `other-tail: , C.clone());`: 1

## Full list (file, line, shape, postfix, heuristic arg note, line text)
- **000__04b_file_directory_operations.rs**:136 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", file_list.clone());
  ```
- **000__04b_file_directory_operations.rs**:139 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", found_files.clone());
  ```
- **005_args.rs**:15 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
          println!("Arg: {}", __SHV_a.with(|v| v.borrow().clone()));
  ```
- **009_arrays.rs**:77 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", { let __sh_idx = 1; let __sh_num = __SHV_arr.with(|v| v.borrow().len()) as i64; let __sh_pos = if __sh_idx < 0 { __sh_num + __sh_idx } else { __sh_idx }; if __sh_pos >= 0 && __sh_pos < __sh_num { __SHV_arr.with(|v| v.borrow()[__sh_pos as usize].clone()) } else { String::new() } });
  ```
- **010_substring_loop.rs**:30 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
          print!("{}", ch.clone());
  ```
- **011_substring_loop_param.rs**:36 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
          print!("{}", ch.clone());
  ```
- **013_parameter_expansion.rs**:7 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `other-tail: .to_uppercase());` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", name.clone().to_uppercase());
  ```
- **013_parameter_expansion.rs**:8 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `other-tail: .to_lowercase());` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", name.clone().to_lowercase());
  ```
- **013_parameter_expansion.rs**:12 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", { let __sh_str: String = path.clone(); let __sh_delim: &str = "/"; match __sh_str.rfind(__sh_delim) { Some(__sh_begin) => __sh_str[__sh_begin + __sh_delim.len()..].to_string(), None => __sh_str } });
  ```
- **013_parameter_expansion.rs**:13 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", { let __sh_str: String = path.clone(); let __sh_delim: &str = "/"; match __sh_str.rfind(__sh_delim) { Some(__sh_begin) => __sh_str[..__sh_begin].to_string(), None => __sh_str } });
  ```
- **013_parameter_expansion.rs**:21 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", { let __sh_value = __SHV_maybe.with(|v| v.borrow().clone()); if __sh_value.is_empty() { "default".to_string() } else { __sh_value.to_string() } });
  ```
- **013_parameter_expansion.rs**:22 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", { let __sh_value = __SHV_maybe.with(|v| v.borrow().clone()); if __sh_value.is_empty() { let __sh_default = "default".to_string(); __SHV_maybe.with(|v| *v.borrow_mut() = __sh_default.clone()); __sh_default.clone() } else { __sh_value } });
  ```
- **013_parameter_expansion.rs**:23 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", { let __sh_value = __SHV_maybe.with(|v| v.borrow().clone()); if __sh_value.is_empty() { eprintln!("sh2: {}: {}", "maybe", "error".to_string()); std::process::exit(1); } __sh_value });
  ```
- **024_parameter_expansion_case.rs**:4 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `other-tail: .to_uppercase());` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", name.clone().to_uppercase());
  ```
- **024_parameter_expansion_case.rs**:5 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `other-tail: .to_lowercase());` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", name.clone().to_lowercase());
  ```
- **025_parameter_expansion_advanced.rs**:4 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", { let __sh_str: String = path.clone(); let __sh_delim: &str = "/"; match __sh_str.rfind(__sh_delim) { Some(__sh_begin) => __sh_str[__sh_begin + __sh_delim.len()..].to_string(), None => __sh_str } });
  ```
- **025_parameter_expansion_advanced.rs**:5 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", { let __sh_str: String = path.clone(); let __sh_delim: &str = "/"; match __sh_str.rfind(__sh_delim) { Some(__sh_begin) => __sh_str[..__sh_begin].to_string(), None => __sh_str } });
  ```
- **027_parameter_expansion_defaults.rs**:7 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", { let __sh_value = __SHV_maybe.with(|v| v.borrow().clone()); if __sh_value.is_empty() { "default".to_string() } else { __sh_value.to_string() } });
  ```
- **027_parameter_expansion_defaults.rs**:8 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", { let __sh_value = __SHV_maybe.with(|v| v.borrow().clone()); if __sh_value.is_empty() { let __sh_default = "default".to_string(); __SHV_maybe.with(|v| *v.borrow_mut() = __sh_default.clone()); __sh_default.clone() } else { __sh_value } });
  ```
- **027_parameter_expansion_defaults.rs**:9 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", { let __sh_value = __SHV_maybe.with(|v| v.borrow().clone()); if __sh_value.is_empty() { eprintln!("sh2: {}: {}", "maybe", "error".to_string()); std::process::exit(1); } __sh_value });
  ```
- **028_arrays_indexed.rs**:7 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", arr[1].clone());
  ```
- **028_arrays_indexed.rs**:14 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
          print!("{} ", __SHV_x.with(|v| v.borrow().clone()));
  ```
- **051_primes.rs**:119 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("First 10: {}", { let __sh_value = __SHV_primes.with(|v| v.borrow().clone()); let __sh_offset = if 0 < 0 { (__sh_value.len() as i64 + 0).max(0) } else { 0 } as usize; let __sh_offset = __sh_offset.min(__sh_value.len()); let __sh_len = if 10 < 0 { __sh_value.len() as i64 - __sh_offset as i64 } else { 10 };                          let __sh_start = __sh_offset.max(0) as usize; let __sh_stop = ((__sh_start as i64 + __sh_len).max(__sh_start as i64)).min(__sh_value.len() as i64) as usize; let __sh_stop = __sh_stop.max(__sh_start);                          __sh_value[__sh_start..__sh_stop].join(" ") });
  ```
- **051_primes.rs**:120 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("Last 10: {}", { let __sh_value = __SHV_primes.with(|v| v.borrow().clone()); let __sh_offset = if -10 < 0 { (__sh_value.len() as i64 + -10).max(0) } else { -10 } as usize; let __sh_offset = __sh_offset.min(__sh_value.len()); let __sh_len = if i64::MIN < 0 { __sh_value.len() as i64 - __sh_offset as i64 } else { i64::MIN };                          let __sh_start = __sh_offset.max(0) as usize; let __sh_stop = ((__sh_start as i64 + __sh_len).max(__sh_start as i64)).min(__sh_value.len() as i64) as usize; let __sh_stop = __sh_stop.max(__sh_start);                          __sh_value[__sh_start..__sh_stop].join(" ") });
  ```
- **055_factorize.rs**:31 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      print!("Factors of {}: ", n.clone());
  ```
- **055_factorize.rs**:66 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", factors.clone());
  ```
- **057_case.rs**:229 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
          println!("Processing text file: {}", __SHV_filename.with(|v| v.borrow().clone()));
  ```
- **057_case.rs**:231 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
          println!("Processing shell script: {}", __SHV_filename.with(|v| v.borrow().clone()));
  ```
- **057_case.rs**:233 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
          println!("Processing Python file: {}", __SHV_filename.with(|v| v.borrow().clone()));
  ```
- **057_case.rs**:235 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
          println!("Unknown file type: {}", __SHV_filename.with(|v| v.borrow().clone()));
  ```
- **062_02_complex_parameter_expansions.rs**:4 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", { let __sh_str: String = complex_var.clone(); let __sh_delim: &str = "o"; match __sh_str.find(__sh_delim) { Some(__sh_begin) => __sh_str[__sh_begin + __sh_delim.len()..].to_string(), None => __sh_str } });
  ```
- **062_02_complex_parameter_expansions.rs**:5 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", { let __sh_str: String = complex_var.clone(); let __sh_delim: &str = "o"; match __sh_str.rfind(__sh_delim) { Some(__sh_begin) => __sh_str[__sh_begin + __sh_delim.len()..].to_string(), None => __sh_str } });
  ```
- **062_02_complex_parameter_expansions.rs**:6 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", { let __sh_str: String = complex_var.clone(); let __sh_delim: &str = "o"; match __sh_str.rfind(__sh_delim) { Some(__sh_begin) => __sh_str[..__sh_begin].to_string(), None => __sh_str } });
  ```
- **062_02_complex_parameter_expansions.rs**:7 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", { let __sh_str: String = complex_var.clone(); let __sh_delim: &str = "o"; match __sh_str.find(__sh_delim) { Some(__sh_begin) => __sh_str[..__sh_begin].to_string(), None => __sh_str } });
  ```
- **062_12_complex_string_interpolation.rs**:20 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", message.clone());
  ```
- **062_14_complex_array_operations.rs**:8 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("Array: {}", __SHV_array.with(|v| v.borrow().clone()).join(" "));
  ```
- **062_14_complex_array_operations.rs**:10 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("First item: {}", { let __sh_idx = 0; let __sh_num = __SHV_array.with(|v| v.borrow().len()) as i64; let __sh_pos = if __sh_idx < 0 { __sh_num + __sh_idx } else { __sh_idx }; if __sh_pos >= 0 && __sh_pos < __sh_num { __SHV_array.with(|v| v.borrow()[__sh_pos as usize].clone()) } else { String::new() } });
  ```
- **062_hard_to_lex.rs**:171 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("Array: {}", __SHV_array.with(|v| v.borrow().clone()).join(" "));
  ```
- **062_hard_to_lex.rs**:173 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("First item: {}", { let __sh_idx = 0; let __sh_num = __SHV_array.with(|v| v.borrow().len()) as i64; let __sh_pos = if __sh_idx < 0 { __sh_num + __sh_idx } else { __sh_idx }; if __sh_pos >= 0 && __sh_pos < __sh_num { __SHV_array.with(|v| v.borrow()[__sh_pos as usize].clone()) } else { String::new() } });
  ```
- **063_01_deeply_nested_arithmetic.rs**:52 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("Deeply nested arithmetic result: {}", result.clone());
  ```
- **063_04_complex_parameter_expansion.rs**:30 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", { let __sh_idx = 0; let __sh_num = __SHV_array.with(|v| v.borrow().len()) as i64; let __sh_pos = if __sh_idx < 0 { __sh_num + __sh_idx } else { __sh_idx }; if __sh_pos >= 0 && __sh_pos < __sh_num { __SHV_array.with(|v| v.borrow()[__sh_pos as usize].clone()) } else { String::new() } });
  ```
- **063_12_complex_eval.rs**:6 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("Eval result: {}", __SHV_result.with(|v| v.borrow().clone()));
  ```
- **063_15_complex_function_definition.rs**:20 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("Sum: {}", result.clone());
  ```
- **063_15_complex_function_definition.rs**:22 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `other-tail: , y.clone());` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("Args: {} {}", x.clone(), y.clone());
  ```
- **063_hard_to_parse.rs**:443 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", { let __sh_idx = 0; let __sh_num = __SHV_array.with(|v| v.borrow().len()) as i64; let __sh_pos = if __sh_idx < 0 { __sh_num + __sh_idx } else { __sh_idx }; if __sh_pos >= 0 && __sh_pos < __sh_num { __SHV_array.with(|v| v.borrow()[__sh_pos as usize].clone()) } else { String::new() } });
  ```
- **064_06_nested_arithmetic_expressions.rs**:12 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `other-tail: , j.clone());` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("i={}, j={}", i.clone(), j.clone());
  ```
- **064_07_complex_array_operations.rs**:92 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("Config: {}", __SHV_sorted.with(|v| v.borrow().clone()).join(" "));
  ```
- **064_10_nested_function_definitions.rs**:23 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("Outer: {}, Inner: {}", __SHV_outer_var.with(|v| v.borrow().clone()), inner_var.clone());
  ```
- **064_13_complex_string_manipulation.rs**:7 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("Basename: {}", basename.clone());
  ```
- **064_13_complex_string_manipulation.rs**:8 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("Extension: {}", extension.clone());
  ```
- **064_13_complex_string_manipulation.rs**:9 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("Uppercase: {}", uppercase.clone());
  ```
- **064_13_complex_string_manipulation.rs**:10 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("Lowercase: {}", lowercase.clone());
  ```
- **064_16_function_complex_argument_handling.rs**:29 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
              println!("Processing: {}", __SHV_file.with(|v| v.borrow().clone()));
  ```
- **064_17_complex_while_loop_nested_conditionals.rs**:94 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
                      println!("User: {} (UID: {}) - {}", __SHV_user.with(|v| v.borrow().clone()), __SHV_uid.with(|v| v.borrow().clone()), __SHV_home.with(|v| v.borrow().clone()));
  ```
- **064_18_array_slicing_manipulation.rs**:12 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("Middle: {}", __SHV_middle.with(|v| v.borrow().clone()).join(" "));
  ```
- **064_18_array_slicing_manipulation.rs**:13 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("First half: {}", __SHV_first_half.with(|v| v.borrow().clone()).join(" "));
  ```
- **064_18_array_slicing_manipulation.rs**:14 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("Last half: {}", __SHV_last_half.with(|v| v.borrow().clone()).join(" "));
  ```
- **064_19_complex_pattern_matching_extended_globs.rs**:146 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
              println!("Text file: {}", __SHV_file.with(|v| v.borrow().clone()));
  ```
- **064_19_complex_pattern_matching_extended_globs.rs**:148 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
              println!("Data file: {}", __SHV_file.with(|v| v.borrow().clone()));
  ```
- **064_19_complex_pattern_matching_extended_globs.rs**:150 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
              println!("Other file: {}", __SHV_file.with(|v| v.borrow().clone()));
  ```
- **064_20_nested_subshells_environment_variables.rs**:12 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("Inner: LOG_LEVEL={}, DEBUG={}", __SHV_LOG_LEVEL.with(|v| v.borrow().clone()), { let __sh_value = __SHV_DEBUG.with(|v| v.borrow().clone()); if __sh_value.is_empty() { "unset".to_string() } else { __sh_value.to_string() } });
  ```
- **064_20_nested_subshells_environment_variables.rs**:14 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("Outer: LOG_LEVEL={}, DEBUG={}", __SHV_LOG_LEVEL.with(|v| v.borrow().clone()), __SHV_DEBUG.with(|v| v.borrow().clone()));
  ```
- **064_21_complex_string_interpolation_multiple_variables.rs**:8 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", message.clone());
  ```
- **064_24_advanced_parameter_expansion.rs**:186 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `other-tail: , sanitized.clone(), uppercase.clone());` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("Input: '{}' -> Sanitized: '{}' -> Uppercase: '{}'", input.clone(), sanitized.clone(), uppercase.clone());
  ```
- **064_hard_to_generate.rs**:695 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
              println!("Text file: {}", __SHV_file.with(|v| v.borrow().clone()));
  ```
- **064_hard_to_generate.rs**:697 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
              println!("Data file: {}", __SHV_file.with(|v| v.borrow().clone()));
  ```
- **064_hard_to_generate.rs**:699 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
              println!("Other file: {}", __SHV_file.with(|v| v.borrow().clone()));
  ```
- **064_hard_to_generate.rs**:710 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("Inner: LOG_LEVEL={}, DEBUG={}", __SHV_LOG_LEVEL.with(|v| v.borrow().clone()), { let __sh_value = __SHV_DEBUG.with(|v| v.borrow().clone()); if __sh_value.is_empty() { "unset".to_string() } else { __sh_value.to_string() } });
  ```
- **070_gnuisms_thorough.rs**:204 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("mid={}", __SHV_z.with(|v| v.borrow().clone()).chars().skip((2) as usize).take((3) as usize).collect::<String>());
  ```
- **070_gnuisms_thorough.rs**:205 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("tail={}", __sh_substr(&__SHV_z.with(|v| v.borrow().clone()), 5, i64::MIN));
  ```
- **070_gnuisms_thorough.rs**:206 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("neg={}", __sh_substr(&__SHV_z.with(|v| v.borrow().clone()), -3, i64::MIN));
  ```
- **070_gnuisms_thorough.rs**:210 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("idx={}", { let __sh_idx = 1; let __sh_num = __SHV_arr.with(|v| v.borrow().len()) as i64; let __sh_pos = if __sh_idx < 0 { __sh_num + __sh_idx } else { __sh_idx }; if __sh_pos >= 0 && __sh_pos < __sh_num { __SHV_arr.with(|v| v.borrow()[__sh_pos as usize].clone()) } else { String::new() } });
  ```
- **070_gnuisms_thorough.rs**:212 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("all={}", __SHV_arr.with(|v| v.borrow().clone()).join(" "));
  ```
- **070_gnuisms_thorough.rs**:255 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
          println!("aa[{}]={}", __SHV_k.with(|v| v.borrow().clone()), __SHV_aa.with(|v| v.borrow().get(&__SHV_k.with(|v| v.borrow().clone())).cloned().unwrap_or_default()));
  ```
- **071_while_ifs_read.rs**:73 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
              println!("Line: {}", __SHV_line.with(|v| v.borrow().clone()));
  ```
- **078_arithmetic_double_paren.rs**:9 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("i={}", i.clone());
  ```
- **078_arithmetic_double_paren.rs**:13 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("j={}", j.clone());
  ```
- **081_nested_functions.rs**:21 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", __SHV_msg.with(|v| v.borrow().clone()));
  ```
- **082_sort_locale.rs**:6 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `other-tail: }; __sh_lines.sort_by(|__sh_left, __sh_right| __sort_key(__s` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", { let __sh_text: String = "c\na\nb".to_string(); let mut __sh_lines: Vec<String> = if __sh_text.is_empty() { Vec::new() } else { let mut __sh_collected: Vec<String> = __sh_text.split('\n').map(|__sh_line| __sh_line.to_string()).collect(); if __sh_text.ends_with('\n') { __sh_collected.pop(); } __sh_collected }; let __sort_key = |__sh_line: &String| -> String { __sh_line.clone() }; __sh_lines.sort_by(|__sh_left, __sh_right| __sort_key(__sh_left).cmp(&__sort_key(__sh_right)));  __sh_lines.join("\n") });
  ```
- **084_while_pipeline.rs**:73 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
              println!("{}", __SHV_word.with(|v| v.borrow().clone()).to_uppercase());
  ```
- **087_function_cmd_sub.rs**:17 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", val.clone());
  ```
- **102_pipeline_failure_sort.rs**:5 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `other-tail: }; __sh_lines.sort_by(|__sh_left, __sh_right| __sort_key(__s` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", { let __sh_text: String = "c\nb\na".to_string(); let mut __sh_lines: Vec<String> = if __sh_text.is_empty() { Vec::new() } else { let mut __sh_collected: Vec<String> = __sh_text.split('\n').map(|__sh_line| __sh_line.to_string()).collect(); if __sh_text.ends_with('\n') { __sh_collected.pop(); } __sh_collected }; let __sort_key = |__sh_line: &String| -> String { __sh_line.clone() }; __sh_lines.sort_by(|__sh_left, __sh_right| __sort_key(__sh_left).cmp(&__sort_key(__sh_right)));  __sh_lines.join("\n") });
  ```
- **102_pipeline_failure_sort.rs**:7 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `other-tail: }; __sh_lines.sort_by(|__sh_left, __sh_right| { let (__sh_st` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", { let __sh_text: String = "3\n1\n2".to_string(); let mut __sh_lines: Vec<String> = if __sh_text.is_empty() { Vec::new() } else { let mut __sh_collected: Vec<String> = __sh_text.split('\n').map(|__sh_line| __sh_line.to_string()).collect(); if __sh_text.ends_with('\n') { __sh_collected.pop(); } __sh_collected }; let __sort_key = |__sh_line: &String| -> String { __sh_line.clone() }; __sh_lines.sort_by(|__sh_left, __sh_right| { let (__sh_state, __sh_put) = (__sort_key(__sh_left).trim().parse::<f64>().unwrap_or(0.0), __sort_key(__sh_right).trim().parse::<f64>().unwrap_or(0.0)); __sh_state.partial_cmp(&__sh_put).unwrap_or(std::cmp::Ordering::Equal) });  __sh_lines.join("\n") });
  ```
- **103_pipeline_failure_multi.rs**:3 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `other-tail: }; __sh_lines.sort_by(|__sh_left, __sh_right| __sort_key(__s` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", { let __sh_text: String = { let __sh_text: String = { let __sh_from_set: Vec<char> = " ".chars().collect(); let __sh_to_set: Vec<char> = "\n".chars().collect(); "hello world".to_string().chars().map(|__sh_ch| match __sh_from_set.iter().position(|&__sh_from_ch| __sh_from_ch == __sh_ch) { Some(__sh_begin) => __sh_to_set[__sh_begin.min(__sh_to_set.len() - 1)], None => __sh_ch }).collect::<String>() }; let mut __sh_lines: Vec<String> = if __sh_text.is_empty() { Vec::new() } else { let mut __sh_collected: Vec<String> = __sh_text.split('\n').map(|__sh_line| __sh_line.to_string()).collect(); if __sh_text.ends_with('\n') { __sh_collected.pop(); } __sh_collected }; let __sort_key = |__sh_line: &String| -> String { __sh_line.clone() }; __sh_lines.sort_by(|__sh_left, __sh_right| __sort_key(__sh_left).cmp(&__sort_key(__sh_right)));  __sh_lines.join("\n") }; let __sh_num: i64 = 2; let __sh_lines: Vec<&str> = __sh_text.split('\n').collect(); let __sh_count = __sh_lines.len(); if __sh_num <= 0 { String::new() } else { let __sh_stop = (__sh_num as usize).min(__sh_count); __sh_lines[..__sh_stop].join("\n") } });
  ```
- **105_background_copy_semantics.rs**:26 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("x={}", __SHV_x.with(|v| v.borrow().clone()));
  ```
- **arithmetic-equality.rs**:10 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      print!("n=[{}]\n", __SHV_n.with(|v| v.borrow().clone()));
  ```
- **arithmetic-vs-command-subshell.rs**:3 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      print!("result={}\n", { let __sh_value = result.clone(); if __sh_value.is_empty() { "empty".to_string() } else { __sh_value.to_string() } });
  ```
- **array-assignment-variable-subscript.rs**:3 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", filesystem_options[1].clone());
  ```
- **array-subscript.rs**:3 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", arr[1].clone());
  ```
- **at-var-default.rs**:5 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", OPTS.clone());
  ```
- **bench-strlen.rs**:3 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `.len()` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("len={}", (s.clone().len() as i64));
  ```
- **bench-strremove.rs**:3 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("short-prefix={}", { let __sh_str: String = s.clone(); let __sh_delim: &str = ":"; match __sh_str.find(__sh_delim) { Some(__sh_begin) => __sh_str[__sh_begin + __sh_delim.len()..].to_string(), None => __sh_str } });
  ```
- **bench-strremove.rs**:4 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("long-prefix={}", { let __sh_str: String = s.clone(); let __sh_delim: &str = ":"; match __sh_str.rfind(__sh_delim) { Some(__sh_begin) => __sh_str[__sh_begin + __sh_delim.len()..].to_string(), None => __sh_str } });
  ```
- **bench-strremove.rs**:5 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("short-suffix={}", { let __sh_str: String = s.clone(); let __sh_delim: &str = ":"; match __sh_str.rfind(__sh_delim) { Some(__sh_begin) => __sh_str[..__sh_begin].to_string(), None => __sh_str } });
  ```
- **bench-strremove.rs**:6 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("long-suffix={}", { let __sh_str: String = s.clone(); let __sh_delim: &str = ":"; match __sh_str.find(__sh_delim) { Some(__sh_begin) => __sh_str[..__sh_begin].to_string(), None => __sh_str } });
  ```
- **bench-substr.rs**:3 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `.chars()` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("sub={}", s.clone().chars().skip((2) as usize).take((3) as usize).collect::<String>());
  ```
- **builtin-system-open3.rs**:79 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("Hostname: {}", hostname.clone());
  ```
- **case-pattern-paren.rs**:144 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      print!("cpu=[{}]\n", cpu.clone());
  ```
- **case-pattern-paren.rs**:147 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      print!("unknown: cpu=[{}]\n", cpu.clone());
  ```
- **case-pattern-pipe-paren.rs**:144 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      print!("cpu=[{}]\n", cpu.clone());
  ```
- **case-pattern-star-pipe.rs**:144 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      print!("cpu=[{}]\n", cpu.clone());
  ```
- **dollar-at-default-quoted.rs**:5 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", ARGS.clone());
  ```
- **dollar-at-with-default.rs**:5 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", ARGS.clone());
  ```
- **dollar-positional-arithmetic.rs**:172 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      print!("n=[{}]\n", __SHV_n.with(|v| v.borrow().clone()));
  ```
- **dollar-question-in-bracket.rs**:24 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
          print!("LIBSSL=[{}]\n", LIBSSL.clone());
  ```
- **dqs-nested-dollar.rs**:4 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", name.clone());
  ```
- **echo-complex-pipeline.rs**:4 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", result.clone());
  ```
- **egrep-not-native.rs**:23 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", result.clone());
  ```
- **escaped-paren-command-subst.rs**:23 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      print!("x=[{}]\n", x.clone());
  ```
- **eval-assign.rs**:8 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("y={}", __SHV_y.with(|v| v.borrow().clone()));
  ```
- **grep_p.rs**:146 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("adapter2=[{}]", { let __sh_value = ADAPTER.clone(); if __sh_value.is_empty() { "EMPTY".to_string() } else { __sh_value.to_string() } });
  ```
- **grep_p.rs**:164 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("adapter3=[{}]", { let __sh_value = ADAPTER3.clone(); if __sh_value.is_empty() { "EMPTY".to_string() } else { __sh_value.to_string() } });
  ```
- **grep_p.rs**:295 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("pgrep-no-match=[{}]", { let __sh_value = CPID.clone(); if __sh_value.is_empty() { "EMPTY".to_string() } else { __sh_value.to_string() } });
  ```
- **hash-in-var.rs**:3 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", x.clone());
  ```
- **heredoc-with-redirect-same-line.rs**:108 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      print!("heredoc+same-line-redirect content=[{}]\n", { let __sh_ch = __sh_catf(&vec![__SHV_tmpf.with(|v| v.borrow().clone())]); __SH_RC.store(if __sh_ch.is_some() { 0 } else { 1 }, Ordering::Relaxed); __sh_ch.unwrap_or_default() });
  ```
- **id-cmdsub.rs**:309 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("--- [{}] ---", label.clone());
  ```
- **id-cmdsub.rs**:313 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("  exitcode: {}", ec.clone());
  ```
- **id-cmdsub.rs**:316 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
          println!("  stdout  : {}", so.clone());
  ```
- **id-cmdsub.rs**:322 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
          println!("  stderr  : {}", se.clone());
  ```
- **mixed-quoting.rs**:4 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", z.clone());
  ```
- **mixed-quoting.rs**:6 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      print!("x=[{}]\n", x.clone());
  ```
- **param-expand-multiline.rs**:3 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", x.clone());
  ```
- **parameter-expansion-pattern.rs**:4 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `other-tail: , C.clone());` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{} {}", A.clone(), C.clone());
  ```
- **parse-and-or-chain-with-assign.rs**:67 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", result.clone());
  ```
- **parse-arithmetic-extra-paren.rs**:17 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      print!("x=[{}]\n", x.clone());
  ```
- **parse-arithmetic-nested-array.rs**:5 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", j.clone());
  ```
- **parse-arithmetic-nested-array.rs**:6 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      print!("arr=[{}]\n", { let __sh_value = arr[0].clone(); if __sh_value.is_empty() { "".to_string() } else { __sh_value.to_string() } });
  ```
- **parse-array-assignment.rs**:3 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", arr[1].clone());
  ```
- **parse-bare-quote-in-function.rs**:9 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      print!("RESULT=[{}]\n", __SHV_RESULT.with(|v| v.borrow().clone()));
  ```
- **parse-comment-in-brace.rs**:9 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      print!("tmp=[{}]\n", tmp.clone());
  ```
- **parse-db-status-fmt.rs**:23 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", LIBSSL.clone());
  ```
- **parse-default-value-no-colon.rs**:4 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", UMASK.clone());
  ```
- **parse-default-value-plain-dash.rs**:3 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", MYVAR.clone());
  ```
- **parse-dollar-at-default.rs**:5 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", opts.clone());
  ```
- **parse-dollar-in-param-expand.rs**:3 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", x.clone());
  ```
- **parse-dollar-keyword-var.rs**:71 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      print!("prog=[{}]\n", prog.clone());
  ```
- **parse-dollar-paren-or.rs**:19 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", r.clone());
  ```
- **parse-dollar-paren-or.rs**:21 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      print!("x=[{}]\n", __SHV_x.with(|v| v.borrow().clone()));
  ```
- **parse-dollars-in-string.rs**:12 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
          println!("{}", __SHV_i.with(|v| v.borrow().clone()));
  ```
- **parse-dollars-in-string.rs**:20 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
          println!("{}", __SHV_i.with(|v| v.borrow().clone()));
  ```
- **parse-error-dollar-question-in-regex.rs**:37 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", cmd.clone());
  ```
- **parse-error-export-empty.rs**:4 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      print!("ENV=[{}]\n", ENV.clone());
  ```
- **parse-heredoc-dqs-backtick-question.rs**:23 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", myvar.clone());
  ```
- **parse-heredoc-or-dangling.rs**:132 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      print!("wrote {} bytes\n", __sh_atoi(&__sh_split_ifs(&{ let (__sh_ch, __sh_res) = __sh_capture_rc(&format!("{} < {}", "'wc' '-c'".to_string(), __sh_q(&__SHV_f.with(|v| v.borrow().clone())))); __SH_RC.store(__sh_res, Ordering::Relaxed); __sh_ch }, " \t\n").join(" ")));
  ```
- **parse-param-pattern-match.rs**:162 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", { let __sh_str: String = basename.clone(); if let Some(__sh_res) = __sh_str.strip_prefix("git-") { __sh_res.to_string() } else { __sh_str } });
  ```
- **parse-parameter-pattern.rs**:3 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", { let __sh_str: String = path.clone(); let __sh_delim: &str = "/"; match __sh_str.find(__sh_delim) { Some(__sh_begin) => __sh_str[..__sh_begin].to_string(), None => __sh_str } });
  ```
- **parse-parameter-pattern.rs**:4 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", { let __sh_str: String = path.clone(); let __sh_delim: &str = "/"; match __sh_str.find(__sh_delim) { Some(__sh_begin) => __sh_str[__sh_begin + __sh_delim.len()..].to_string(), None => __sh_str } });
  ```
- **parse-test-with-source.rs**:10 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      print!("var=[{}]\n", __SHV_var.with(|v| v.borrow().clone()));
  ```
- **positional-dollar-at-params.rs**:23 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
          println!("arg={}", __SHV_a.with(|v| v.borrow().clone()));
  ```
- **printf-format-and-v.rs**:6 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("name={}", name.clone());
  ```
- **question-in-singlequote.rs**:23 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", LIBSSL.clone());
  ```
- **qx-scalar-var-with-builtin.rs**:23 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", result.clone());
  ```
- **qx-sed-in-command-var.rs**:33 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", result.clone());
  ```
- **qx-uname-in-command-var.rs**:23 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", system.clone());
  ```
- **qx-var-builtin-sed.rs**:33 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", all_interfaces.clone());
  ```
- **qx-var-builtin-uname.rs**:23 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", os.clone());
  ```
- **readlink_example.rs**:23 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("vi resolves to: {}", target.clone());
  ```
- **readlink_example.rs**:25 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("python3 resolves to: {}", target2.clone());
  ```
- **readlink_flags.rs**:25 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("Existing: {}", existing.clone());
  ```
- **readlink_flags.rs**:26 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("Missing:  {}", missing.clone());
  ```
- **readlink_flags.rs**:27 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("Full:     {}", full.clone());
  ```
- **readlink_relative.rs**:23 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("Corepack resolves to: {}", relative.clone());
  ```
- **readonly-cmdsub.rs**:238 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("--- [{}] ---", label.clone());
  ```
- **readonly-cmdsub.rs**:242 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("  exitcode: {}", ec.clone());
  ```
- **readonly-cmdsub.rs**:245 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
          println!("  stdout  : {}", so.clone());
  ```
- **readonly-cmdsub.rs**:251 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
          println!("  stderr  : {}", se.clone());
  ```
- **sed-backtick.rs**:23 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", RESULT.clone());
  ```
- **sed-redirect-to-qx.rs**:33 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", result.clone());
  ```
- **subshell-heredoc-close.rs**:67 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      print!("var after eval=[{}]\n", __SHV_var.with(|v| v.borrow().clone()));
  ```
- **tail-standalone.rs**:23 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", LAST_LINE.clone());
  ```
- **test_simple_function.rs**:56 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("File {} has {} bytes", __SHV_file.with(|v| v.borrow().clone()), size.clone());
  ```
- **test_system_builtin.rs**:139 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", result1.clone());
  ```
- **test_system_builtin.rs**:140 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", result2.clone());
  ```
- **tsv-string-accumulate-loop.rs**:6 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", tsv.clone());
  ```
- **tty-cmdsub.rs**:157 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("Using terminal device: {}", { let __sh_value = __SHV_TTY_DEV.with(|v| v.borrow().clone()); if __sh_value.is_empty() { "NONE".to_string() } else { __sh_value.to_string() } });
  ```
- **tty-cmdsub.rs**:401 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("--- [{}] ---", label.clone());
  ```
- **tty-cmdsub.rs**:405 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("  exitcode: {}", ec.clone());
  ```
- **tty-cmdsub.rs**:408 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
          println!("  stdout  : {}", so.clone());
  ```
- **tty-cmdsub.rs**:415 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
          println!("  stderr  : {}", se.clone());
  ```
- **typeset-cmdsub.rs**:92 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("After 'typeset -r rovar=immutable': rovar='{}'", __SHV_rovar.with(|v| v.borrow().clone()));
  ```
- **typeset-cmdsub.rs**:98 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: heuristic: other/complex
  ```rust
      println!("After 'typeset -l lc=\"HELLO WORLD\"': lc='{}'", __SHV_lc.with(|v| v.borrow().clone()));
  ```
- **typeset-cmdsub.rs**:101 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: heuristic: other/complex
  ```rust
      println!("After 'lc=\"ANOTHER TEST\"':           lc='{}'", __SHV_lc.with(|v| v.borrow().clone()));
  ```
- **typeset-cmdsub.rs**:106 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: heuristic: other/complex
  ```rust
      println!("After 'typeset -u uc=\"hello world\"': uc='{}'", __SHV_uc.with(|v| v.borrow().clone()));
  ```
- **typeset-cmdsub.rs**:109 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: heuristic: other/complex
  ```rust
      println!("After 'uc=\"another test\"':            uc='{}'", __SHV_uc.with(|v| v.borrow().clone()));
  ```
- **typeset-cmdsub.rs**:133 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("After 'typeset -a arr=(10 20 30)': arr=({})", __SHV_arr.with(|v| v.borrow().clone()).join(" "));
  ```
- **typeset-cmdsub.rs**:134 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("arr[0]='{}' arr[1]='{}' arr[2]='{}'", { let __sh_idx = 0; let __sh_num = __SHV_arr.with(|v| v.borrow().len()) as i64; let __sh_pos = if __sh_idx < 0 { __sh_num + __sh_idx } else { __sh_idx }; if __sh_pos >= 0 && __sh_pos < __sh_num { __SHV_arr.with(|v| v.borrow()[__sh_pos as usize].clone()) } else { String::new() } }, { let __sh_idx = 1; let __sh_num = __SHV_arr.with(|v| v.borrow().len()) as i64; let __sh_pos = if __sh_idx < 0 { __sh_num + __sh_idx } else { __sh_idx }; if __sh_pos >= 0 && __sh_pos < __sh_num { __SHV_arr.with(|v| v.borrow()[__sh_pos as usize].clone()) } else { String::new() } }, { let __sh_idx = 2; let __sh_num = __SHV_arr.with(|v| v.borrow().len()) as i64; let __sh_pos = if __sh_idx < 0 { __sh_num + __sh_idx } else { __sh_idx }; if __sh_pos >= 0 && __sh_pos < __sh_num { __SHV_arr.with(|v| v.borrow()[__sh_pos as usize].clone()) } else { String::new() } });
  ```
- **typeset-cmdsub.rs**:149 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("original='{}'", __SHV_original.with(|v| v.borrow().clone()));
  ```
- **typeset-cmdsub.rs**:151 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("ref='{}'", __SHV_original.with(|v| v.borrow().clone()));
  ```
- **typeset-cmdsub.rs**:155 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("original='{}'", __SHV_original.with(|v| v.borrow().clone()));
  ```
- **typeset-cmdsub.rs**:157 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("ref='{}'", __SHV_original.with(|v| v.borrow().clone()));
  ```
- **typeset-cmdsub.rs**:174 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("After set_global(): global_var='{}'", __SHV_global_var.with(|v| v.borrow().clone()));
  ```
- **typeset-cmdsub.rs**:180 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("tracetest='{}'", tracetest.clone());
  ```
- **typeset-cmdsub.rs**:211 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("singlearr[0]='{}'  singlearr[1]='{}'", { let __sh_idx = 0; let __sh_num = __SHV_singlearr.with(|v| v.borrow().len()) as i64; let __sh_pos = if __sh_idx < 0 { __sh_num + __sh_idx } else { __sh_idx }; if __sh_pos >= 0 && __sh_pos < __sh_num { __SHV_singlearr.with(|v| v.borrow()[__sh_pos as usize].clone()) } else { String::new() } }, { let __sh_idx = 1; let __sh_num = __SHV_singlearr.with(|v| v.borrow().len()) as i64; let __sh_pos = if __sh_idx < 0 { __sh_num + __sh_idx } else { __sh_idx }; if __sh_pos >= 0 && __sh_pos < __sh_num { __SHV_singlearr.with(|v| v.borrow()[__sh_pos as usize].clone()) } else { String::new() } });
  ```
- **typeset-cmdsub.rs**:217 | shape: `with-form (__SHV_...with(|v| v.borrow().clone()) or shv! form)` | postfix: `none (clone is final before close)` | arg: heuristic: other/complex
  ```rust
      println!("After 'typeset plain=\"just a string\"': plain='{}'", __SHV_plain.with(|v| v.borrow().clone()));
  ```
- **typeset-cmdsub.rs**:229 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("x={}", x.clone());
  ```
- **uname-in-qx.rs**:23 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", system.clone());
  ```
- **var-hash-pattern.rs**:3 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", x.clone());
  ```
- **variable-default-with-hash.rs**:3 | shape: `other (clone not from .borrow().clone() in that token form)` | postfix: `none (clone is final before close)` | arg: likely sole/primary arg (heuristic)
  ```rust
      println!("{}", { let __sh_str: String = p.clone(); let __sh_delim: &str = "/"; match __sh_str.rfind(__sh_delim) { Some(__sh_begin) => __sh_str[__sh_begin + __sh_delim.len()..].to_string(), None => __sh_str } });
  ```
