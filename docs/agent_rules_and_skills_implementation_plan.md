# Agent Rules, Skills & Hooks — Research Findings and Implementation Plan

## 1. Executive Summary

This document consolidates research findings from **`nicolargo/glances`** (`develop` branch) and prominent **C++17 open-source projects** (`ggml-org/llama.cpp`, `shader-slang/slang`, `BehaviorTree/BehaviorTree.CPP`, `ClickHouse/ClickHouse`, `lvgl/lvgl`, `duckdb/duckdb`), and defines a phased implementation plan to upgrade `.agents/rules/`, `.agents/skills/`, and `.agents/hooks.json` across this repository.

### Current Repository Audit

The repository currently defines **12 rule files** under `.agents/rules/` and **9 skills** under `.agents/skills/`:

| Current Trigger State | Count | Rule Files |
| :--- | :---: | :--- |
| **`always_on`** | 6 | [compliance.md](../.agents/rules/compliance.md), [domain-modeling.md](../.agents/rules/domain-modeling.md), [iwyu-cstdint.md](../.agents/rules/iwyu-cstdint.md), [relative-paths-docs.md](../.agents/rules/relative-paths-docs.md), [verification-checklist.md](../.agents/rules/verification-checklist.md), [zen-principles.md](../.agents/rules/zen-principles.md) |
| **No `trigger` frontmatter** | 6 | [architecture.md](../.agents/rules/architecture.md), [communication.md](../.agents/rules/communication.md), [cpp17-raii.md](../.agents/rules/cpp17-raii.md), [doxygen.md](../.agents/rules/doxygen.md), [git-commits.md](../.agents/rules/git-commits.md), [testing.md](../.agents/rules/testing.md) |

### Key Gaps Identified

1. **Critical rules are not `always_on`:** [communication.md](../.agents/rules/communication.md) (applies to every reply), [architecture.md](../.agents/rules/architecture.md) (prevents Qt leakage into Core libraries during design and coding), and [cpp17-raii.md](../.agents/rules/cpp17-raii.md) (governs all C++17 code) lack `trigger` frontmatter.
2. **Context budget inefficiency:** Antigravity enforces a **24 KB per-file cap** and a **20,000-token aggregate rules budget** (`defaultRulesBudget`) for `always_on` rules—over-budget rules are demoted to file-path pointers. Currently, [relative-paths-docs.md](../.agents/rules/relative-paths-docs.md) and diagram-heavy rules consume `always_on` budget even on unrelated turns.
3. **Missing C++17 & agent-safety guardrails:** No explicit ban on unbounded recursion / `std::regex` on untrusted network payloads, no wire-protocol spec-sync requirement, no anti-slop comment rule, no `new-protocol-lib` or `sanitize-and-tidy` skills, and no lifecycle hook preventing `git commit --no-verify`.

---

## 2. Research Findings: `nicolargo/glances` (`develop` Branch)

Glances organizes its AI agent configuration across a root `CLAUDE.md`, `.claude/docs/` (`architecture.md`, `commands.md`), `.claude/settings.json`, and 17 modular skills under `.claude/skills/`. The following language-agnostic patterns map directly to `PelcoD-Controller`:

| Glances Source | Pattern | Value for `PelcoD-Controller` |
| :--- | :--- | :--- |
| `CLAUDE.md` (§1–4) | **Four Behavioral Guardrails:** (1) *Think Before Coding* — state assumptions, surface tradeoffs, ask when ambiguous; (2) *Simplicity First* — minimum code, no speculative abstractions; (3) *Surgical Changes* — never reformat/refactor adjacent code, remove only orphans *your* edits created; (4) *Goal-Driven Execution* — `Step -> verify: [check]` loop. | Extends [communication.md](../.agents/rules/communication.md) to eliminate speculative abstractions and clarify assumptions *before* editing code. |
| `.claude/skills/review.md` | **Severity-Tiered Review Output** (**Blocking / Suggestion / Nit**) with explicit checks for dead code, silent error swallowing, $O(n^2)$ regressions, and cross-platform compatibility. | Standardizes review output in [code-review/SKILL.md](../.agents/skills/code-review/SKILL.md) with clear merge blockers vs. nits. |
| `.claude/skills/SKILL-security.md` | **Network & Credential Hardening Checklist:** never expose secrets/tokens in plain text logs or responses, document exposed-mode warnings, verify middleware/validation order. | Directly applicable to network-facing modules (`libs/Onvif`, RTSP/HTTP endpoints, discovery services). |
| `.claude/skills/new-plugin.md` | **Interactive Scaffolding Skill:** prompts for component name/purpose, then scaffolds the exact directory layout, base class contract, and registration hooks. | Blueprint for a **`new-protocol-lib`** skill that scaffolds `libs/<Protocol>/` with `ITransport` seam, CMakeLists, value objects, zero-Qt isolation, and GTest target. |
| `.claude/docs/commands.md` | **Single-File Command Cheat Sheet:** exact build, targeted test, lint, and format commands. | Eliminates guesswork around CMake presets, `ctest`, `--gtest_filter`, and Python verification scripts. |
| `.claude/settings.json` | **`PreToolUse` Hook (`block-no-verify`)** blocking `--no-verify` on Git commands, plus a **read deny-list** for `build/**`, `.git/**`, and generated artifacts. | Prevents agents from bypassing pre-commit/IWYU checks and stops wasted context reads on build directories. |

---

## 3. Research Findings: Well-Known C++17 Open-Source Projects

Live instruction files (`AGENTS.md`, `CLAUDE.md`, `.github/copilot-instructions.md`, and `skills/`) were inspected from six production C/C++ repositories:

| Project | Source File | Transferable Rule / Skill | Target Subsystem / File |
| :--- | :--- | :--- | :--- |
| **`ggml-org/llama.cpp`** | `skills/code-review/SKILL.md` | **Untrusted Input & Recursion Bounds:** Require an explicit depth limit *inside* every recursive parser (not only at callers) and **ban `std::regex` on untrusted input** (`libstdc++` recurses per character and can overflow 512 KB–1 MB thread stacks). Flag mutual recursion, recursive `std::function`, and visitor dispatch. | `libs/Onvif` (XML/SOAP), `libs/Klv`, `libs/Nmea`, `libs/PelcoDCore`, `libs/ViscaCore` |
| **`ggml-org/llama.cpp`** | `AGENTS.md` | **Anti-Slop Comment & ASCII Source Policy:** Write code first; comment only non-obvious invariants (**why**, not **what**); never reference the chat/task in comments; ban non-ASCII typography (`—`, `→`, `×`) in C++ source/comments (use `-`, `->`, `x`). | All `libs/` and `apps/` C++ files |
| **`ggml-org/llama.cpp`** | `skills/code-review/SKILL.md` | **Approach & Design Gate:** When a diff introduces a new component, evaluate *approach* before syntax: reuse over reinvention, RAII ownership over manual "is it still alive?" flags, right-sized machinery, and root cause vs. symptom. | [code-review/SKILL.md](../.agents/skills/code-review/SKILL.md) |
| **`ClickHouse/ClickHouse`** | `.claude/CLAUDE.md` | **Wire-Protocol Spec Sync:** Any change altering bytes on the wire (framing, opcodes, checksums, packet fields) must update the matching protocol spec under `docs/protocols/` in the same change. | `libs/PelcoDCore`, `libs/ViscaCore`, `libs/SightlineCore`, `libs/Klv`, `libs/Nmea`, `docs/protocols/` |
| **`shader-slang/slang`** | `CLAUDE.md` | **Token-Efficient Build Logs & C++17 `if`-init:** Suppress verbose build stdout on success and print logs only on failure (`cmd >/dev/null 2>&1 \|\| cmd`); prefer `if (auto x = ...; x)` over unused-variable macros. | `.agents/docs/commands.md`, [cpp17-raii.md](../.agents/rules/cpp17-raii.md) |
| **`BehaviorTree/BehaviorTree.CPP`** | `CLAUDE.md` | **`compile_commands.json` + `clang-tidy` + Targeted GTest Loop:** Export `CMAKE_EXPORT_COMPILE_COMMANDS=ON`, run `clang-tidy` against it, and run focused tests via `--gtest_filter="Suite.Test*"`. | `.agents/skills/sanitize-and-tidy/SKILL.md`, `.agents/docs/commands.md` |
| **`lvgl/lvgl`** | `.github/copilot-instructions.md` | **Real-Time / Embedded Discipline:** Order struct fields largest-alignment-first to minimize padding; prefer graceful degradation + logging over `assert` for recoverable runtime failures; flag heap allocations in hot callbacks. | [cpp17-raii.md](../.agents/rules/cpp17-raii.md), [compliance.md](../.agents/rules/compliance.md) |
| **`duckdb/duckdb`** | `AGENTS.md` | **Build Configuration Matrix:** Use `RelWithDebInfo` for fast iteration and `Debug` + ASan/UBSan (`-fsanitize=address,undefined`) for memory/UB verification. | `.agents/skills/sanitize-and-tidy/SKILL.md` |

---

## 4. Target Architecture & Trigger Strategy

### ASCII Diagram: Tiered Rule, Skill & Hook Loading Architecture

```
+-------------------------------------------------------------------------------+
|               TIERED AGENT CUSTOMIZATION ARCHITECTURE                         |
|                                                                               |
|  [Tier 1: Always-On Rules]  (Loaded every turn; kept compact < 20k budget)    |
|    • communication.md        (Concise tone, Think Before Coding, Surgical)    |
|    • architecture.md         (Tiered boundaries, Zero-Qt Core, Wire Sync)     |
|    • compliance.md           (MISRA/CERT, 0-heap noexcept, Recursion bounds)  |
|    • verification-checklist  (Compact pre-output gate indexing all rules)     |
|                                                                               |
|  [Tier 2: Glob-Scoped Rules] (Auto-loaded only when matching files touched)   |
|    • cpp17-raii.md           --> **/*.{h,hpp,cpp}                             |
|    • iwyu-cstdint.md         --> **/*.{h,hpp,cpp}                             |
|    • zen-principles.md       --> **/*.{h,hpp,cpp}                             |
|    • domain-modeling.md      --> libs/**/*.{h,hpp,cpp}                        |
|    • relative-paths-docs.md  --> **/*.md                                      |
|    • testing.md              --> tests/**/*                                   |
|                                                                               |
|  [Tier 3: On-Demand Skills & Model-Decision Rules] (Progressive disclosure)   |
|    • Existing: code-review, cpp-verification, diagnosing-bugs, doxygen-docs,  |
|                domain-modeling, git-commit, iwyu-cstdint, relative-paths-docs,|
|                tdd-bug-fixing                                                 |
|    • New:      new-protocol-lib, sanitize-and-tidy, security-audit            |
|    • Reference: .agents/docs/commands.md                                      |
|                                                                               |
|  [Tier 4: Lifecycle Hooks (.agents/hooks.json)] (Deterministic enforcement)   |
|    • PreToolUse (run_command): Block `git commit/push --no-verify`            |
+-------------------------------------------------------------------------------+
```

### Mermaid Diagram: Context-Aware Rule Activation Flow

```mermaid
flowchart TD
    Turn["User Turn / Agent Action"] --> T1

    subgraph T1["Tier 1: Always-On (4 Compact Rules)"]
        R1["communication.md"]
        R2["architecture.md"]
        R3["compliance.md"]
        R4["verification-checklist.md"]
    end

    T1 --> FileCheck{"Files Touched?"}
    FileCheck -->|"*.h / *.hpp / *.cpp"| T2Cpp["Tier 2 (C++ Glob):<br/>cpp17-raii, iwyu-cstdint,<br/>zen-principles, domain-modeling"]
    FileCheck -->|"*.md"| T2Doc["Tier 2 (Docs Glob):<br/>relative-paths-docs"]
    FileCheck -->|"tests/**"| T2Test["Tier 2 (Tests Glob):<br/>testing"]

    T1 --> TaskCheck{"Specialized Workflow?"}
    TaskCheck -->|"Review / Scaffold / Audit / Sanitize"| T3["Tier 3 (On-Demand Skills):<br/>code-review, new-protocol-lib,<br/>sanitize-and-tidy, security-audit"]

    T1 --> ToolCheck{"run_command Tool Call?"}
    ToolCheck -->|"git ... --no-verify"| T4["Tier 4 (PreToolUse Hook):<br/>Block Bypass & Exit Non-Zero"]
```

### Complete Trigger Matrix for `.agents/rules/`

| Rule File | Current Trigger | Target Trigger | Target Glob / Scope |
| :--- | :--- | :--- | :--- |
| [communication.md](../.agents/rules/communication.md) | *(none)* | **`always_on`** | All turns |
| [architecture.md](../.agents/rules/architecture.md) | *(none)* | **`always_on`** | All turns |
| [compliance.md](../.agents/rules/compliance.md) | `always_on` | **`always_on`** | All turns |
| [verification-checklist.md](../.agents/rules/verification-checklist.md) | `always_on` | **`always_on`** | All turns |
| [cpp17-raii.md](../.agents/rules/cpp17-raii.md) | *(none)* | **`glob`** | `**/*.{h,hpp,cpp}` |
| [iwyu-cstdint.md](../.agents/rules/iwyu-cstdint.md) | `always_on` | **`glob`** | `**/*.{h,hpp,cpp}` |
| [zen-principles.md](../.agents/rules/zen-principles.md) | `always_on` | **`glob`** | `**/*.{h,hpp,cpp}` |
| [domain-modeling.md](../.agents/rules/domain-modeling.md) | `always_on` | **`glob`** | `libs/**/*.{h,hpp,cpp}` |
| [relative-paths-docs.md](../.agents/rules/relative-paths-docs.md) | `always_on` | **`glob`** | `**/*.md` |
| [testing.md](../.agents/rules/testing.md) | *(none)* | **`glob`** | `tests/**/*` |
| [doxygen.md](../.agents/rules/doxygen.md) | *(none)* | **`model_decision`** | Documenting public APIs |
| [git-commits.md](../.agents/rules/git-commits.md) | *(none)* | **`model_decision`** | Composing commit messages |

---

## 5. Detailed Phased Implementation Plan

### Phase 1: Rebalance Rule Triggers & Upgrade Core `always_on` Rules *(Completed)*

**Goal:** Ensure the 4 universal rules are `always_on`, scope the remaining 8 rules to `glob` or `model_decision`, and merge Glances' behavioral guardrails into [communication.md](../.agents/rules/communication.md).

1. **Update [communication.md](../.agents/rules/communication.md):**
   - Add `trigger: always_on` YAML frontmatter.
   - Add **Think Before Coding** (state assumptions explicitly, surface tradeoffs, ask before guessing on ambiguous requirements).
   - Add **Simplicity First** (no speculative abstractions or unrequested configurability).
   - Expand **Surgical Changes** with Glances' orphan rule: remove unused imports/variables created by *your* edits, but mention (do not delete) pre-existing dead code unless asked.
   - Add **Goal-Driven Execution**: express multi-step plans as `Step -> verify: [check]`.
   - Add **Build/Artifact Read Hygiene**: avoid reading generated `build/**` or `.git/**` directories unless explicitly debugging build output.
2. **Update [architecture.md](../.agents/rules/architecture.md):**
   - Add `trigger: always_on` YAML frontmatter.
   - Add **Wire-Protocol Spec Sync** (from ClickHouse): any change altering framing, opcodes, checksums, or wire fields must update the matching protocol spec in `docs/protocols/` in the same change.
3. **Update Remaining 8 Rule Frontmatters:**
   - Set `trigger: glob` with `globs:` on `cpp17-raii.md`, `iwyu-cstdint.md`, `zen-principles.md`, `domain-modeling.md`, `relative-paths-docs.md`, and `testing.md` per the Trigger Matrix above.
   - Set `trigger: model_decision` with concise `description:` on `doxygen.md` and `git-commits.md`.
4. **Verify Phase 1:**
   - Confirm every file in `.agents/rules/*.md` has valid YAML frontmatter and is strictly under 24 KB.
   - Confirm total byte/token size of the 4 `always_on` rules stays comfortably under the 20,000-token aggregate budget.

---

### Phase 2: Strengthen C++17 Safety, Hot-Path & Anti-Slop Rules *(Completed)*

**Goal:** Incorporate the highest-impact C++17 engineering guardrails from `llama.cpp`, `shader-slang`, and `lvgl`.

1. **Update [compliance.md](../.agents/rules/compliance.md):**
   - Add **Untrusted Input & Bounded Recursion** section:
     - Every recursive parser (ONVIF XML/SOAP, KLV, NMEA, protocol decoders) must enforce an explicit depth bound *inside* the recursive function itself (not solely at a caller).
     - **Ban `std::regex` on untrusted network/serial input** (prevents `libstdc++` stack overflow via per-character recursion).
     - Watch for hidden recursion (mutual recursion, recursive `std::function`, visitor/virtual dispatch).
2. **Update [cpp17-raii.md](../.agents/rules/cpp17-raii.md):**
   - Add **Anti-Slop Comments & ASCII-Only Source** section (from `llama.cpp`):
     - Write code first; add inline comments only for non-obvious invariants (**why**, not **what**).
     - Never reference the current chat prompt or user conversation in comments.
     - Use ASCII equivalents (`-`, `->`, `x`, `...`) instead of Unicode typography (`—`, `→`, `×`, `…`) in C++ source and comments.
   - Add **C++17 Idioms & Real-Time Layout** section (from `shader-slang` & `lvgl`):
     - Prefer C++17 `if`-init (`if (auto v = parse(); v)`) over unused-variable macros.
     - Order struct members largest-alignment-first to minimize padding in hot-path value types and packet structs.
     - Prefer graceful degradation + structured logging over `assert` for recoverable runtime failures.
3. **Update [verification-checklist.md](../.agents/rules/verification-checklist.md):**
   - Add checklist items for: (a) bounded recursion / no `std::regex` on untrusted inputs, (b) wire-protocol spec sync when wire bytes change, and (c) ASCII-only comments that explain *why* without referencing the conversation.
4. **Verify Phase 2:**
   - Check that no rule contradicts existing MISRA/CERT/IWYU/Zen rules.

---

### Phase 3: Upgrade Existing Skills & Add New C++17 / Scaffolding Skills *(Completed)*

**Goal:** Close operational workflow gaps by upgrading `code-review`, adding 3 focused skills, and creating a single-file command reference.

1. **Upgrade [code-review/SKILL.md](../.agents/skills/code-review/SKILL.md):**
   - Add **Approach & Design Gate** (from `llama.cpp`) for diffs introducing new components: reuse over reinvention, RAII ownership over manual liveness flags, right-sized machinery, root cause vs. symptom.
   - Add **Untrusted Input & Complexity Checks**: recursion bounds, `std::regex` ban, $O(n^2)$ lookups in hot loops, credential/secret redaction in network logs/responses.
   - Standardize output grouping into **Blocking / Suggestion / Nit** (from Glances `review.md`).
2. **Create `.agents/skills/new-protocol-lib/SKILL.md`:**
   - Interactive scaffolding skill (inspired by Glances `new-plugin.md` and `llama.cpp` `add-new-model`):
     - Prompts for library name, protocol spec, transport type (`ITransport`), and namespace.
     - Scaffolds `libs/<Name>/` with `CMakeLists.txt`, co-located `.h`/`.cpp` files (`#pragma once`, `<cstdint>`, `std::`), strong value objects, zero-Qt isolation, `tests/<Name>/` GTest target, and `docs/protocols/<name>.md` spec stub.
3. **Create `.agents/skills/sanitize-and-tidy/SKILL.md`:**
   - Guided workflow (inspired by `BehaviorTree.CPP` & `DuckDB`):
     - Configure with `CMAKE_EXPORT_COMPILE_COMMANDS=ON`.
     - Run `clang-tidy` on changed translation units.
     - Build/run targeted Google Tests (`--gtest_filter`) under ASan + UBSan (`-fsanitize=address,undefined`) with token-efficient build logging (suppress stdout on success, print full log on failure).
4. **Create `.agents/skills/security-audit/SKILL.md`:**
   - Focused audit skill (inspired by Glances `SKILL-security.md` & `llama.cpp`):
     - Audits `libs/Onvif`, RTSP/HTTP handlers, and binary/text protocol parsers for credential exposure, untrusted recursion depth, integer overflow in frame lengths, and heap allocations inside `noexcept` receive paths.
5. **Create `.agents/docs/commands.md`:**
   - Single concise reference for CMake configure/build (Linux + Windows), targeted GTest runs, `verify_iwyu_cstdint.py`, and `verify_relative_paths.py`.
6. **Verify Phase 3:**
   - Confirm each new skill has valid `name` and `description` YAML frontmatter and concise, actionable steps.

---

### Phase 4: Add Lifecycle Hooks (`.agents/hooks.json`) *(Completed)*

**Goal:** Deterministically prevent accidental bypassing of repository safety checks (inspired by Glances `.claude/settings.json`).

1. **Create `.agents/scripts/block_no_verify.py`** (cross-platform Python 3 script supporting both Windows PowerShell and Linux bash):
   - Reads the `PreToolUse` JSON payload from stdin (`toolCall.args.CommandLine`).
   - Emits `{"decision": "deny", "reason": "..."}` for `git commit` with `--no-verify` / `-n` and `git push` with `--no-verify` (ignoring quoted commit messages and allowing `git push -n` / `--dry-run`).
   - Emits `{"decision": "ask"}` for all allowed commands so default permission rules (and Always Allow cache) remain active.
2. **Create `.agents/hooks.json`** (commands run with CWD set to `.agents/`):
   ```json
   {
     "block-no-verify": {
       "PreToolUse": [
         {
           "matcher": "run_command",
           "hooks": [
             {
               "type": "command",
               "command": "python3 scripts/block_no_verify.py",
               "timeout": 5
             }
           ]
         }
       ]
     }
   }
   ```
3. **Verify Phase 4:**
   - Unit-test `.agents/scripts/block_no_verify.py` from `.agents/` with sample `PreToolUse` JSON payloads:
     - `git commit -m "Core: fix frame parser"` -> `{"decision": "ask"}` (allowed).
     - `git commit -m "add --no-verify guard"` -> `{"decision": "ask"}` (allowed).
     - `git push -n origin main` -> `{"decision": "ask"}` (allowed; `--dry-run`).
     - `git commit --no-verify -m "wip"` / `git commit -an -m "wip"` -> `{"decision": "deny", ...}` (blocked).
     - `git push --no-verify` -> `{"decision": "deny", ...}` (blocked).

---

### Phase 5: End-to-End Verification & Acceptance Criteria *(Completed)*

Run the following verification checks after completing Phases 1–4 (and adding root [AGENTS.md](../AGENTS.md)):

| Check | Command / Action | Acceptance Criterion |
| :--- | :--- | :--- |
| **Relative doc paths** | `python3 .agents/skills/relative-paths-docs/scripts/verify_relative_paths.py --strict` | `0` violations across `AGENTS.md`, `docs/`, and `.agents/` |
| **Per-file rule size cap** | Inspect byte size of `AGENTS.md` and all `.agents/rules/*.md` | Every rule `< 24,000` bytes |
| **Always-on budget** | Sum byte/token count of `AGENTS.md` + the 4 `always_on` rules | Well below `20,000` tokens (target `< 6,000` tokens) |
| **Hook dry-run** | Pipe test JSON payloads to `.agents/scripts/block_no_verify.py` from `.agents/` | Denies `--no-verify` (`{"decision": "deny"}`), allows normal git commands (`{"decision": "ask"}`) |
| **Skill discovery** | Inspect YAML frontmatter of all `.agents/skills/*/SKILL.md` | Valid `name` + `description` on all 12 skills |

---

## 6. Summary of Planned File Changes

| Action | Path | Phase |
| :--- | :--- | :---: |
| Modify | `.agents/rules/communication.md` | 1 |
| Modify | `.agents/rules/architecture.md` | 1 |
| Modify | `.agents/rules/compliance.md` | 2 |
| Modify | `.agents/rules/cpp17-raii.md` | 1, 2 |
| Modify | `.agents/rules/verification-checklist.md` | 2 |
| Modify | `.agents/skills/cpp-verification/SKILL.md` | 2 |
| Modify | `.agents/rules/domain-modeling.md`, `iwyu-cstdint.md`, `zen-principles.md`, `relative-paths-docs.md`, `testing.md`, `doxygen.md`, `git-commits.md` | 1 |
| Modify | `.agents/skills/code-review/SKILL.md` | 3 |
| Create | `.agents/skills/new-protocol-lib/SKILL.md` | 3 |
| Create | `.agents/skills/sanitize-and-tidy/SKILL.md` | 3 |
| Create | `.agents/skills/security-audit/SKILL.md` | 3 |
| Create | `.agents/docs/commands.md` | 3 |
| Create | `.agents/scripts/block_no_verify.py` | 4 |
| Create | `.agents/hooks.json` | 4 |
| Create | `AGENTS.md` | 5 |
