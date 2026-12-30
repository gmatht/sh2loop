# Rust first-blocker re-ranking — 2026-12-12 실측

**SRC_HASH:** `2dcb756c51949cfb`
**스냅샷:** `harness/snapshots/rust-dogfood-2dcb756c51949cfb/src/` (292 `.rs` + 50 `.node` + 2 `.py`)
**SRC_HASH 기록:** `harness/snapshots/rust-dogfood-2dcb756c51949cfb/SRC_HASH.txt`
**원시 로그:** `harness/logs/rust-dogfood-2dcb756c51949cfb.log`
**요약:** `harness/logs/rust-dogfood-2dcb756c51949cfb-summary.md`
**실행:** `bash harness/rust-dogfood.sh` (MODE=full, PAR=8, TMO=120s)
**스코어보드:** LOWERED 13/292 (4.5%), refused 279, timeout 0

---

## 1. 스코어보드

| | 값 |
|---|---|
| pass (rc=0) | 13 |
| refuse (rc=1) | 279 |
| timeout (rc=124) | 0 |
| total | 292 |

통과 13파일: `ast_annotations.rs`, `ast.rs`, `debug.rs`, `lib.rs`, `parser/errors.rs`, `parser/mod.rs`, `pipeline_native/capabilities/mod.rs`, `render_ext_estree/handlers/argv.rs`, `render_ext_estree/handlers/mod.rs`, `render_ext_expr/handlers/mod.rs`, `render_ext/handlers/mod.rs`, `shir_passes/bad_substitution.rs`, `variable_analysis.rs`.

---

## 2. 첫-블록커 히스토그램 (상위 12)

| 순위 | 클래스 | 수 |
|---|---|---|
| 1 | call to unknown function `X` | 77 |
| 2 | method `X` on receiver (no proven JS-equivalent yet) | 67 |
| 3 | method `X` on array receiver (no proven JS-equivalent yet) | 23 |
| 4 | assignment target (only plain variables are supported) | 20 |
| 5 | expression kind `X` | 7 |
| 6 | `{:?}` on a non-proven-integer argument (Debug != Display) | 6 |
| 7 | tuple destructure (right-hand side must be a proven tuple) | 5 |
| 8 | payload field pattern | 4 |
| 8 | match pattern (unit/payload/registered enum/`X`/literals) | 4 |
| 8 | macro `X` in value position | 4 |
| 8 | item-level macro invocation | 4 |
| 12 | iterator chain (only .iter().map(F).collect()) | 3 |
| 12 | is_empty on unproven receiver | 3 |
| 12 | indexing base (plain variables only) | 3 |
| 12 | condition operand (variable or integer literal only) | 3 |
| 12 | closure parameter pattern | 3 |
| 12 | cast to `X` | 3 |
| 12 | `X` pattern (unit variants, or-patterns, `X`) | 3 |

전체 48 클래스, 합계 279 = refused.

---

## 3. v53 baseline과의 비교

v53(FRONTEND.md)은 **첫-블록커 히스토그램**과 **전체-트리 계측치**를 혼용. 이번 실행은 첫-블록커만 산출하므로, 전체-트리 계측치(1821, 704, 682 등)와 직접 비교 불가. 비교 가능한 건 첫-블록커 카운트.

| 클래스 | v53 (FRONTEND.md) | 이번 첫-블록커 | 비고 |
|---|---|---|---|
| `match pattern` | 30→11 (v0.21), 전체 1821 | 4 | 거의 닫힘 |
| `if-let` 계열 | 6→0 (소멸) | 0 (히스토그램에 없음) | 닫힘 |
| `macro invocation` | 6→0 (eprintln!으로) | 4 (값 위치 매크로) + 4 (아이템-레벨) | 진단 문구 변화 가능성 |
| `for-iterator` | 전체 374 | 6 (for-loop iterator 2 + iterator chain 3 + for-loop iterator chain 1) | v0.12–0.13 효과 |
| `method on receiver` | 전체 682 + string 529 | 94 (receiver 67 + array 23 + string 2 + option 2) | "no proven JS-equivalent yet" 그대로 → 진전 거의 없음 |
| `let` (비식별자) | 전체 704 | 20 (assignment target) | 대응 가능성 |
| `unknown call` | 전체 754 | 77 (call to unknown function, 1위) | 1위이나 `X`로 뭉개짐 |

---

## 4. 재랭킹 (실측 첫-블록커 기준, 높은 가치 순)

### Tier 1 — 가장 큰 열린 구멍

1. **`call to unknown function X` (77, 1위)** — 하위 분류부터. `\`X\`` 세부가 히스토그램 정규화에서 소실됨(지금 `sed`가 백트icked를 `X`로 뭉개고 있음). 77개 파일의 unknown function 호출 대상을 수집·카테고리화하는 마일스톤이 필요. **새 아이디어.**
2. **`method on receiver` 계열 (합계 94)** — "no proven JS-equivalent yet"이 v53부터 그대로. array receiver(23)와 string receiver(2)부터 구체적 타겟. Rust의 가장 큰 열린 문법 갭. **백엔드 교차점:** 메서드 호출 표현은 백엔드 공통 문제.

### Tier 2 — 범위 명확, 구체적 해결

3. **`assignment target` (20)** — 필드/인덱스/분해 할당. 범위 명확.
4. **Iterator 완성 (6)** — v0.12–0.13 효과 확인됨. `.filter`/`.take`/`.enumerate`/`.rev` 등 남은 스텝.
5. **튜플 지원 (7 = destructure 5 + field read 1 + pattern 1)** — 연결된 서브클래스. 통합 지원.

### Tier 3 — 거의 닫힘 / 특수

6. **`match pattern` (4)** — v0.21로 거의 닫힘. 남은 payload 패턴(레코드 저장 계열)이 마지막.
7. **매크로 (8 = value 4 + item-level 4)** — `eprintln!` 선례처럼 하나의 매크로 클래스부터.
8. **`{:?}` (6)** — Debug/Display 선택적 지원. 중간 우선순위.
9. **`expression kind X` (7)** — 모호함. Tier 1의 unknown function과 유사하게 하위 분류 필요.
10. **작은 클래스들 (push 3, option map 2, is_empty 3, first() 1, clear target 1, filter predicate 1, for-loop pattern 1, integer literal suffix 1)** — 메서드/컬렉션 지원의 서브케이스.

---

## 5. "Spawn-lift보다 다른 클래스가 우선하는가?" — 실측 판정

**예. 우선하는 클래스가 여럿.**

- Rust 첫-블록커 1–2위는 `unknown function call`(77)과 `method on receiver` 계열(94). 둘 다 spawn-lift와 무관.
- Rust는 클로저 백엔드(FRONTEND.md 분류). spawn-lift는 클로저 없는 백엔드(C/Java/Zig)에서 의미 큼. Rust에서는 상대적 레버리지 낮음.
- 이 히스토그램에 "프로세스 실행/파이프라인/herestring에서 멈춘 파일"이 큰 클래스로 없음 → Rust에서 프로세스 실행 표현은 현재 주요 블록커 아님.

**Python 측 (참조):** 본문 seam 22줄(`bashReentry` 12 + `bashText` 10)은 재진입 목표(≤90)에 직접 기여. 서브셸/프로세스-치환 줄은 spawn-lift 후보이나, `while`(77 헬퍼 라인) + `range`(23) + `predeclBinding`(171) + `rcStores`(154 헬퍼)가 더 큰 관용구 부채.

**새 아이디어 (제기된 적 없음):**
- **텍스트-처리 lift:** `grep`/`tr`/`cut`/`sort` 같은 텍스트 명령어를 각 백엔드의 네이티브 문자열/이터레이터 연산으로 표현하는 교차 백엔드 lift. Rust: `s.contains()`/`s.chars()`, Python: `__sh_cap(["grep", ...])` → 네이티브 메서드.
- **`unknown function` 하위 분류 마일스톤:** 77개 파일의 unknown function 호출 대상을 수집·카테고리화해 각 하위 클래스의 첫-블록커 수를出す 것.

---

## 6. 검증 및 상태

- 저장된 로그(`harness/logs/rust-dogfood-2dcb756c51949cfb.log`)의 히스토그램과 live 히스토그램(SRC_HASH, 279 총합, 상위 클래스·카운트) 대조 완료 — 일치.
- 스냅샷: 캐시(`/tmp/rust-dogfood-cache/2dcb756c51949cfb/src/`)의 `*.rs` + `*.node` + `*.py`를 `harness/snapshots/.../src/`에 복사, `*.debug`/`*.new` 제외. SRC_HASH.txt 작성.
- `/tmp` 정리 전 검증 완료.

**아직 열린 항목:** 이 아티팩트는 persist만 되었고, commit/push/PR/merge는 계획에 명시되지 않아 수행하지 않음. dogfood 캐시(`/tmp/rust-dogfood-cache/2dcb756c51949cfb/`)와 `/tmp/dogfood_full.log`는 검증 후 정리 예정.
