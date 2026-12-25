# rust-dogfood first-blocker histogram — summary

**SRC_HASH:** `2dcb756c51949cfb`
**Source:** `sh2perl/src/*.rs` (content-hashed snapshot, 292 files)
**Snapshot location:** `harness/snapshots/rust-dogfood-2dcb756c51949cfb/src/`
**SRC_HASH record:** `harness/snapshots/rust-dogfood-2dcb756c51949cfb/SRC_HASH.txt`
**Raw log:** `harness/logs/rust-dogfood-2dcb756c51949cfb.log`
**Run command:** `bash harness/rust-dogfood.sh` (MODE=full, the default)
**PAR:** 8 (default) · **TMO:** 120 s (default) · **Files:** 292
**Run completion:** log complete, exit 0

---

## Scoreboard

| 지표 | 값 |
|---|---|
| LOWERED (pass, rc=0) | 13 / 292 (4.5%) |
| refused (rc=1) | 279 |
| timeout (rc=124) | 0 |
| total | 292 |

---

## Passed files (13)

1. `ast_annotations.rs`
2. `ast.rs`
3. `debug.rs`
4. `lib.rs`
5. `parser/errors.rs`
6. `parser/mod.rs`
7. `pipeline_native/capabilities/mod.rs`
8. `render_ext_estree/handlers/argv.rs`
9. `render_ext_estree/handlers/mod.rs`
10. `render_ext_expr/handlers/mod.rs`
11. `render_ext/handlers/mod.rs`
12. `shir_passes/bad_substitution.rs`
13. `variable_analysis.rs`

---

## First-blocker histogram (all classes, 48 classes, sum = 279 = refused)

각 파일은 **하나의 첫 거부**만 기록됨. `X`는 정규화된 백트icked 세부(detail).

| 순위 | 클래스 | 첫-블록커 수 |
|---|---|---|
| 1 | call to unknown function `X` | 77 |
| 2 | method `X` on receiver (no proven JS-equivalent yet) | 67 |
| 3 | method `X` on array receiver (no proven JS-equivalent yet) | 23 |
| 4 | assignment target (only plain variables are supported) | 20 |
| 5 | expression kind `X` | 7 |
| 6 | `{:?}` on a non-proven-integer argument (Debug != Display) | 6 |
| 7 | tuple destructure (right-hand side must be a proven tuple) | 5 |
| 8 | payload field pattern (a plain name, `X`, a literal, or Some/None) | 4 |
| 8 | match pattern (only unit variants, payload variants of a registered enum, `X`/`X`, literals, and `X`) | 4 |
| 8 | macro `X` in value position | 4 |
| 8 | item-level macro invocation (creates state / selects code) | 4 |
| 12 | push target (a plain variable receiver is required) | 3 |
| 12 | iterator chain (only SRC.iter()[.map(closure-or-fn)].collect()) | 3 |
| 12 | is_empty on unproven receiver | 3 |
| 12 | indexing base (plain variables only) | 3 |
| 12 | condition operand (variable or integer literal only) | 3 |
| 12 | closure parameter pattern | 3 |
| 12 | cast to `X` | 3 |
| 12 | `X` pattern (only unit variants, or-patterns of them, and `X`) | 3 |
| 20 | vec! arguments: expected `X` | 2 |
| 20 | option map (one inline closure) | 2 |
| 20 | method `X` on string receiver (no proven JS-equivalent yet) | 2 |
| 20 | method `X` on option receiver (no proven JS-equivalent yet) | 2 |
| 20 | impl of generic/qualified type | 2 |
| 20 | for-loop iterator (ranges and Vec/array iteration only) | 2 |
| 26 | unwrap_or_else with a non-empty default (lazy default not lowered) | 1 |
| 26 | tuple-index field read | 1 |
| 26 | tuple pattern (plain names and `X` only) | 1 |
| 26 | statement form | 1 |
| 26 | semantic attribute on a function | 1 |
| 26 | pattern literal type (only strings, integers, bools) | 1 |
| 26 | no method `X` on struct `X` (dropped: method `X` on receiver) | 1 |
| 26 | no method `X` on struct `X` (dropped: assignment target) | 1 |
| 26 | iterator source length unproven (param-len arrays core request) | 1 |
| 26 | integer literal suffix | 1 |
| 26 | for-loop pattern (destructuring not supported) | 1 |
| 26 | for-loop iterator chain (iter/skip/take only — use .collect() for map/filter/enumerate/rev) | 1 |
| 26 | first() receiver (plain variable only) | 1 |
| 26 | filter predicate (must be a proven boolean) | 1 |
| 26 | clear target (a plain variable receiver is required) | 1 |
| 26 | call target path | 1 |
| 26 | `X` with an explicit return type | 1 |
| 26 | `X` with a value | 1 |
| 26 | `X` receiver (a proven string only) | 1 |
| 26 | `X` on an unproven (non-array) receiver | 1 |
| 26 | `X` on a compound subject in value/condition position | 1 |
| 26 | `X` (its initializer does not lower) | 1 |

**합계: 279** (refused 수와 일치)

---

## v53 baseline vs now (측정 방식 차이 주의)

| 지표 | v53 (FRONTEND.md) | 이번 실측 |
|---|---|---|
| 파일 수 | 208 | 292 (+84) |
| LOWERED | 14 (6.7%) | 13 (4.5%) |
| refused | 194 | 279 |
| 블록커 클래스 (첫-블록커 기준) | ~24 (부분 기록) | 48 |
| 집계 방식 | 첫-블록커 히스토그램 + 전체-트리 계측치 혼용 | 첫-블록커 히스토그램만 (각 파일의 첫 거부) |

**주의:** v53은 첫-블록커 히스토그램(예: `let` 13→5, `match pattern` 30→11, `if-let` 6→0, `macro invocation` 6→0)과 **전체 트리의 계측치**(예: `match pattern` 1821, `let` 704, `method on receiver` 682, `method on string` 529, `for-iterator` 374, `match guard` 322, `unknown call` 754, `nested item declarations` 795)를 혼용해서 보고함. 이번 실행은 **첫-블록커 히스토그램만** 산출하므로, "전체 트리 계측치" 계열(v53의 1821, 704 등)과 이번 숫자의 직접 비교는 불가. 비교 가능한 지표는 첫-블록커 카운트.

### v53 첫-블록커 히스토그램에서 이번까지 변화 (추정, 부분 비교)

| 클래스 | v53 상태 (FRONTEND.md) | 이번 첫-블록커 |
|---|---|---|
| `match pattern` | 30→11 (v0.21), 전체 1821 | **4** (첫-블록커) |
| `if-let` 계열 | 6→0 (소멸) | 0 (히스토그램에 없음) |
| `macro invocation` | 6→0 (소멸, eprintln!으로) | 4 (매크로-in-값) + 4 (아이템-레벨 매크로) — 합쳐서 8, 하지만 진단 문구가 달라졌을 수 있음 |
| `for-iterator` | 전체 374 | `for-loop iterator` 2 + `for-loop iterator chain` 1 + `iterator chain` 3 = 6 (첫-블록커) — v0.12–0.13의 효과 |
| `method on receiver` | 전체 682 + `method on string` 529 | `method on receiver` 67 + `array receiver` 23 + `string receiver` 2 + `option receiver` 2 = 94 (첫-블록커). "no proven JS-equivalent yet" 문구 그대로 → 진전 거의 없음 |
| `let` (비식별자) | 전체 704 | `assignment target` 20 (첫-블록커) — 대응 가능성 |
| `unknown call` | 전체 754 | `call to unknown function` 77 (첫-블록커, 1위) |

---

## Re-ranked class list (이번 실측 첫-블록커 기준, 높은 가치 순)

### Tier 1 — 가장 큰 열린 구멍, 즉각 타겟

**1. `call to unknown function X` (77, 1위)**

- 가장 많은 파일이 여기서 멈춤.
- **문제:** `X`로 뭉뚱그려져 하위 클래스 불명. "미등록 내장", "외부 바이너리 호출", "정적 함수 오인용", "제네릭 impl" 등이 섞여 있을 수 있음.
- **행동:** 히스토그램 정규화 시 `\`X\`` 세부를 보존해 하위 클래스 가시화. 지금 `sed`가 백트icked 세부를 `X`로 뭉개서 잃음.
- **새 아이디어 (제기된 적 없음):** 이 클래스의 하위 분류 작업을 명시적으로 마일스톤화할 것. 77개 파일의 `unknown function` 호출 대상을 수집해 카테고리화.

**2. `method on receiver` 계열 (합계 94 = receiver 67 + array 23 + string 2 + option 2, 2–3위)**

- "no proven JS-equivalent yet" 문구가 v53부터 그대로 → 가장 오래 열린 구멍.
- **행동:** array receiver(23)와 string receiver(2)부터 구체적 타겟. 메서드 호출 지원은 Rust 프론트엔드의 핵심 갭.
- **백엔드 교차점:** 메서드 호출 표현은 Rust뿐 아니라 백엔드 공통 문제. 문자열/배열 메서드(`contains`, `split`, `push`, `len`)가 열리면 텍스트-처리 lift와 연결.

### Tier 2 — 범위 명확하고 구체적

**3. `assignment target (only plain variables)` (20, 4위)**

- 복합 할당 대상(필드, 배열 인덱 스, 튜플 분해 할당 등) 미지원.
- **행동:** 필드/인덱스/분해 할당 지원. 범위 명확.

**4. Iterator 완성 (`iterator chain` 3 + `for-loop iterator` 2 + `for-loop iterator chain` 1 = 6)**

- v0.12–0.13 효과 이미 나타남. `.filter`/`.take`/`.enumerate`/`.rev` 등 남은 스텝 계속.
- **행동:** 이터레이터 파이프라인 완성.

**5. `tuple destructure` (5) + `tuple-index field read` (1) + `tuple pattern` (1) = 7**

- 튜플 지원 완성. 서로 연결된 서브클래스.
- **행동:** 튜플 분해, 인덱싱, 패턴 통합 지원.

### Tier 3 — 거의 닫혔거나 특수

**6. `match pattern` (4)** — v0.21로 거의 닫힘. 남은 4개는 payload 패턴(레코드 저장 계열). 마지막 조각.

**7. 매크로 (`macro in value` 4 + `item-level macro` 4 = 8)** — v0.21 `eprintln!` 선례처럼 하나의 매크로 클래스부터 접근.

**8. `{:?} on non-proven-integer` (6)** — Debug/Display 선택적 지원. 중간 우선순위.

**9. `expression kind X` (7)** — 모호함. 하위 분류 필요 (Tier 1의 unknown function과 유사한 문제).

**10. `push target` (3) / `option map` (2) / `is_empty` (3) / `first()` (1) / `clear target` (1) / `filter predicate` (1) / `for-loop pattern` (1) / `integer literal suffix` (1)** — 각각 작고 구체적. 메서드/컬렉션 지원의 서브케이스.

---

## "Spawn-lift보다 다른 클래스가 우선하는가?" — 실측 판정

**예. 우선하는 클래스가 여럿 있습니다.**

- Rust 첫-블록커 1–2위는 `unknown function call`(77)과 `method on receiver` 계열(94). 둘 다 spawn-lift와 무관.
- Rust는 클로저 백엔드(FRONTEND.md 분류: Rust/JS/Lua = 클로저 백엔드). spawn-lift는 클로저가 없는 백엔드(C/Java/Zig)에서 의미가 크고, Rust에서는 상대적 레버리지 낮음.
- 이 히스토그램에 "프로세스 실행/파이프라인/herestring에서 멈춘 파일"이 큰 클래스로 나타나지 않음 → Rust에서 프로세스 실행 표현은 현재 주요 블록커 아님.
- Python 측: 본문 seam 22줄(`bashReentry` 12 + `bashText` 10)은 재진입 목표(≤90)에 직접 기여. 그 중 서브셸/프로세스-치환 줄은 spawn-lift 후보이나, `while`(77 헬퍼 라인) + `range`(23) + `predeclBinding`(171) + `rcStores`(154 헬퍼)가 더 큰 관용구 부채.

**새 아이디어 (제기된 적 없음):**

- **텍스트-처리 lift:** `grep`/`tr`/`cut`/`sort` 같은 텍스트 명령어를 각 백엔드의 네이티브 문자열/이터레이터 연산으로 표현하는 교차 백엔드 lift. Rust에서는 `s.contains()`/`s.chars()`, Python에서는 `__sh_cap(["grep", ...])` → 네이티브 메서드.
- **`unknown function`의 하위 분류 마일스톤:** 77개 파일의 unknown function 호출 대상을 수집·카테고리화해 각 하위 클래스의 첫-블록커 수를出す 것. 현재는 모두 `X`로 뭉개져 있음.

---

## Files in this artifact set

- `harness/snapshots/rust-dogfood-2dcb756c51949cfb/SRC_HASH.txt` — hash record
- `harness/snapshots/rust-dogfood-2dcb756c51949cfb/src/` — content-hashed snapshot (292 `.rs` + 50 `.node` + 2 `.py`; `*.debug`/`*.new` 제외)
- `harness/logs/rust-dogfood-2dcb756c51949cfb.log` — raw dogfood log (349 lines)
- `harness/logs/rust-dogfood-2dcb756c51949cfb-summary.md` — this file
- `docs/rust-first-blocker-reranking-2dcb756c51949cfb.md` — re-ranking note (작성 예정)

## Verification

검증은 아래 단계에서 수행: 저장된 로그의 히스토그램 블록과 live 히스토그램(SRC_HASH, 279 총합, 상위 클래스·카운트)을 대조. 불일치가 있으면 보고.
