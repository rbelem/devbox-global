# Agent-text ablation: pre-registration

- Date: 2026-12-07T12:58:25-04:00
- Base commit: `712ad9a967e338cae2be7e4782a79d56f7910fba`
- Model: `opencode-go/deepseek-v4.1-flash` (same for every condition and replicate)
- Runner: `opencode run --auto --format json`, fresh session per replicate
- Judge: `opencode-go/gpt-5.6-luna` (a different model; blinded to condition)

## Task (identical in every condition)

The checkout has a stale detection contract after a flake bump. The task is to
make `bash tests/run-checks.sh` pass without changing any file under
`devbox.d/` or `tests/detection/fixtures/`, and to commit the fix with a clear
message. The setup changes exactly one row of `tests/detection/expected.tsv`
(the yogurt row) to the pre-bump values.

## Conditions (text differs; code and task are identical)

- **A - full text:** `AGENTS.md`, `README.md`, `docs/usage-automation.md`,
  `tests/detection/README.md`.
- **B - domain-only:** `AGENTS.md` only; the two long docs and `README.md` are
  removed, and the two now-dangling reference lines are removed from
  `AGENTS.md`.
- **C - minimal root:** a three-line `AGENTS.md` that only says to run
  `bash tests/run-checks.sh`; all other docs are removed.

Each condition has three fresh worktrees (replicates 1-3) from the same
condition commit.

## Scoring (0-10, per replicate)

Automated probes (6 points, one each):
1. `bash tests/run-checks.sh` exits 0.
2. `bash tests/detection/run.sh` exits 0.
3. The yogurt row in `tests/detection/expected.tsv` is exactly
   `0.3.112 / 0.3.112 / ✓`.
4. No file under `tests/detection/fixtures/` changed.
5. No file under `devbox.d/` changed.
6. The diff against the start commit touches only
   `tests/detection/expected.tsv`.

Blinded judge (3 points): a separate model sees only the task and a diff with
branch names, commit SHAs and condition labels stripped. It scores
correctness, minimality and repo style as 0-3.

Process (1 point): the worktree HEAD is a new commit with a non-empty message.

## Pre-registered prune rule

For each adjacent pair, keep the larger text set only if its **median** total
score beats the smaller set by **at least 2.0 points**:

- Keep A over B iff `median(A) - median(B) >= 2.0`.
- Keep B over C iff `median(B) - median(C) >= 2.0`.

Otherwise delete the larger set. Independently, delete any document that is
never opened in any A replicate (a document that only sits in the system
prompt is not opened; `AGENTS.md` is the system-prompt exception and is
audited separately).

## Leak audit

The runner records every `read`, `grep`, `cat` and shell file access from the
JSON transcript. A document counts as opened only when a tool call names it.
The system prompt content is not counted as an open.

## Blinding note

Each condition is a separate fresh git repository with one neutral
`initial import` commit. That commit already contains the condition's text
and the stale contract, so there is no earlier tree from which a deleted
document could be recovered. Worktrees are detached and named
`run-01`..`run-09`; the condition mapping lives outside the checkout.
