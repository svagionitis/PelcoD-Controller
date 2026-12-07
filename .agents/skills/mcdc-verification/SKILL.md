---
name: mcdc-verification
description: >-
  Use this skill to measure and close Modified Condition/Decision Coverage (MC/DC), branch coverage, and fault-injection gaps on Tier 1 Core libraries (protocol parsers, safety limits, state machines, and tracking loops).
---

# MC/DC & Fault-Injection Verification (Tier 1 Core)

On-demand verification workflow inspired by SQLite's DO-178C Level A testing discipline: **MC/DC coverage**, **deterministic fault injection**, and **spec-to-test traceability**—scoped strictly to **Tier 1 Core** libraries (`libs/*` not ending in `Qt`).

Do **not** apply this workflow to Tier 2 (`libs/*Qt`) or Tier 3 (`app-qt/`, `apps/*`) UI code.

---

## 1. Run Coverage Instrumentation

Use `scripts/ci_mcdc_coverage.sh` on Linux/WSL:

```bash
# Single Tier 1 module (fast loop)
./scripts/ci_mcdc_coverage.sh --module Nmea --target TestNmea

# Single module with source-level uncovered branch/MC/DC details
./scripts/ci_mcdc_coverage.sh --module PelcoDCore --show-uncovered

# Generate HTML report in build_mcdc/coverage_html/index.html
./scripts/ci_mcdc_coverage.sh --module Klv --html

# Enforce native MC/DC (fails if compiler < Clang 18)
./scripts/ci_mcdc_coverage.sh --module PelcoDCore --strict-mcdc
```

Toolchain behavior:
- **Clang 18+:** Enables `-fcoverage-mcdc` (`llvm-cov report --show-mcdc-summary --show-branch-summary`).
- **Clang 13-17:** Falls back to branch + region + line coverage (`--show-branch-summary`) unless `--strict-mcdc` is set.
- **GCC 14+ (alternative):** Supports `-fcondition-coverage` with `gcov --conditions`.

---

## 2. Close MC/DC Gaps (Independence Pairs)

For every compound decision (`A && B`, `A || B`, `(A && B) || C`) in parsers, checksums, safety interlocks, and state transitions, verify that **each atomic condition** independently toggles the overall decision outcome while other conditions remain fixed.

Example for `if (isConnected && frameValid)`:

| Case | `isConnected` | `frameValid` | Outcome | Proves Independence Of |
| :--- | :---: | :---: | :---: | :--- |
| 1 | `true` | `true` | `true` | Baseline |
| 2 | `false` | `true` | `false` | `isConnected` (vs Case 1) |
| 3 | `true` | `false` | `false` | `frameValid` (vs Case 1) |

For `N` atomic conditions, MC/DC requires at least `N + 1` test cases (not `2^N`).

---

## 3. Deterministic Fault-Injection Checklist

Before signing off a Tier 1 safety or protocol module, verify coverage of every error path via mock seams (`MockTransport`, synthetic feeds):

1. **Transport faults:** `send()` / `read()` failure, mid-frame disconnect, reconnect recovery.
2. **Framing faults:** Truncated packets, oversized payloads, invalid sync bytes, bad checksums, back-to-back fragmented frames.
3. **Buffer & queue faults:** `CircularByteRing` full/wrap-around, outbound pacing queue saturation, zero-length inputs.
4. **Numeric & state faults:** Clamped min/max limits, NaN/Inf inputs, out-of-order state transitions, timeout expiry.

---

## 4. Spec-to-Test Traceability

When auditing a wire-protocol library (`PelcoDCore`, `ViscaCore`, `Klv`, `Nmea`, `Onvif`):
- Cross-check each normative clause in `docs/protocols/` against a named GTest case.
- Verify no dead or unreachable branches exist. If a branch is genuinely unreachable defensive code, document **why** inline rather than leaving silent uncovered gaps.
- Never weaken assertions or add meaningless calls solely to inflate coverage percentages.
