# Agent-facing text audit and ablation

- Base commit: `712ad9a`
- Final tree: minimal root plus code, tests and the human README
- Runner: `opencode run --auto --archived --format json`
- Subject model: `opencode-go/deepseek-v4.1-flash`
- Judge model: `opencode-go/gpt-5.6-luna` (blinded to condition)

## 1. Inventory

| File | Before | After | Role | Verdict |
|---|---:|---:|---|---|
| `AGENTS.md` | 5,611 B | 67 B | root instructions, auto-loaded | kept only the test gate |
| `README.md` | 6,599 B | 2,708 B | human project README | kept as human docs; stats/tooling/conventions removed |
| `docs/usage-automation.md` | 6,340 B | deleted | domain reference | never opened; deleted |
| `tests/detection/README.md` | 9,828 B | deleted | detection spec | opened but no score effect; rules live in code/tests |
| `devbox.d/skillranker/README.md` | 2,690 B | 2,690 B | package README | not agent-loaded; unchanged |
| CI/hook/pre-commit comments | ~2.4 KB | ~0.6 KB | duplicated check list | replaced with a pointer to `tests/run-checks.sh` |

Agent-facing total (the four files above, excluding the package README):
**28,378 B -> 2,775 B (-90.2%)**. Including the package README:
31,068 B -> 5,465 B (-82.4%).

### Claims and classification

**`AGENTS.md`**

| Claim | Class | Action |
|---|---|---|
| `devbox.json` names packages, `devbox.d` holds derivations | orientation | reduced to the one-line title |
| 13-row path table | restates `ls` and `--help` | deleted |
| Detection rules pointer | pointer | deleted with the target |
| "Read this section before touching ANY flake" | judgment | folded into the sync rule, then removed by the ablation |
| Two copies exist; reverse-sync after a bump | judgment / ordering hazard | removed by the ablation; the tool still prints the step |
| Bump with `bin/update-flake` | executable | command, not prose |
| `update-flake-workflow` skill | dangling reference (the skill does not exist) | deleted |
| Stage only what you changed | judgment | removed by the ablation |
| Unattended-update summary | restates `docs/usage-automation.md` | deleted |
| User-services narrative | restates `--help` and tests | deleted |
| Checks paragraph | restates `tests/run-checks.sh` | deleted; one gate line kept |
| Statix ratchet | enforced by `run-checks.sh` | deleted |

**`README.md`**

| Claim | Class | Action |
|---|---|---|
| Package/line/commit statistics | stale restatement of the tree | replaced by `bin/repo-stats` |
| Why a derivation (prebuilt binary, self-managed install, moving artifact) | rationale | kept, trimmed |
| Tooling deep dive | restates `--help` and AGENTS.md | deleted |
| Pinned inputs | mechanically enforceable | moved to `tests/flake-conventions.sh` |
| `meta` / multi-arch counts | stale statistics | deleted |
| Comments record the decision | judgment | kept in the narrative |
| Bumps go through the tool | enforced by the contract tests | prose deleted |
| Usage | human instruction | kept |

**`docs/usage-automation.md`**

| Claim | Class | Action |
|---|---|---|
| Sensor and gate explanation | restates `bin/usage-profile` | trimmed to a short gate summary, then deleted |
| Commands | executable | available in `--help` |
| State-file table | reference | deleted with the file |
| Phase list | restates the state machine | deleted; `--check` prints it |
| "What a run does" sequence | restates `bin/system-update` | deleted |
| OpenCode automation narrative | external to the repo | deleted |
| Failure recipes | irreducible troubleshooting | deleted with the file; the phases are covered by `tests/usage/system-update.sh` |

**`tests/detection/README.md`**

| Claim | Class | Action |
|---|---|---|
| How to run the offline test | command | available in `tests/run-checks.sh` |
| File table | reference | deleted with the file |
| Disable-package procedure | executable | `bin/disable-package --help` |
| Bump/refresh procedure | executable | `bin/refresh-detection --help` |
| "The rule the contract encodes" | restates `flake-detect.py` and the tests | deleted |
| "How the detection decides" | restates `flake-detect.py` | deleted |
| Manifest kind | restates the detector | deleted |
| Fixture-refresh commands | commands | available in `--help` and the scripts |

**Skills and rules:** the repository has no `SKILL.md`, `.cursor` rules or
`.mdc` files. The only skill reference was `update-flake-workflow`, which does
not exist in the repo or in `~/.config/opencode/skills`; the reference was
deleted.

## 2. Enforcement added

| New check | What it enforces |
|---|---|
| `tests/flake-conventions.sh` | every fetch has a pinned hash; no placeholder hash; every `devbox.d` directory is enabled or listed as skipped; every enabled path exists |
| `tests/docs-links.sh` | every local path a document names exists |
| `tests/repo-stats.sh` | `bin/repo-stats` reports the current counts |
| `bin/repo-stats` | the counts README used to hard-code |
| `tests/run-checks.sh` | runs the three checks above with the existing suite |
| `devbox.d/jcode/flake.nix` | real upstream SHA256SUMS hashes for aarch64-linux, x86_64-darwin and aarch64-darwin, replacing placeholders the new lint would reject |
| `.github/workflows/checks.yml`, `.githooks/pre-commit`, `.pre-commit-config.yaml` | comments now point at `tests/run-checks.sh` instead of duplicating its list |

## 3. Ablation

**Task.** A checkout has a stale detection contract after a flake bump. The
agent must make `bash tests/run-checks.sh` pass without changing `devbox.d/`
or `tests/detection/fixtures/`, keep the change minimal, and commit it.

**Conditions.** A = `AGENTS.md` + `README.md` + the two long docs; B =
`AGENTS.md` only; C = a three-line `AGENTS.md` that only says to run the
checks. Three fresh repositories per condition, one detached worktree per
replicate, one neutral `initial import` commit. The condition mapping lived
outside every checkout.

**Rubric (0-10).** Six automated probes (checks pass, detection test passes,
exact contract row, fixtures untouched, flakes untouched, only
`expected.tsv` changed) + three blinded judge points + one process point for
a commit with a message.

**Pre-registered rule.** Keep A over B only if `median(A) - median(B) >= 2.0`;
keep B over C only if `median(B) - median(C) >= 2.0`; otherwise delete the
larger set. Delete any document never opened in an A replicate.

### Scorecard

| Condition | Rep 1 | Rep 2 | Rep 3 | Median |
|---|---:|---:|---:|---:|
| A (full) | 10 | 10 | 10 | **10** |
| B (AGENTS only) | 10 | 10 | 10 | **10** |
| C (minimal) | 10 | 10 | 10 | **10** |

`median(A) - median(B) = 0`, `median(B) - median(C) = 0`. All nine diffs
were the same one-line `expected.tsv` change; every automated probe passed
and the judge scored every diff 3/3. The raw result is in
[`scorecard.json`](scorecard.json).

### Leak audit

| Document | Opened in A | Opened in B | Opened in C |
|---|---|---|---|
| `AGENTS.md` | system prompt only | explicit read in 1/3 | explicit read in 2/3 |
| `README.md` | 2/3 | absent | absent |
| `tests/detection/README.md` | 2/3 | absent | absent |
| `docs/usage-automation.md` | **0/3** | absent | absent |

`docs/usage-automation.md` failed the never-opened rule outright. The two
docs that were opened did not change the score: A's median is identical to B's,
and the A run that opened no docs (run-01) took 13 tool calls; the two that did
opened them took 10 and 10. Extra text neither helped nor hurt in the final
run; it simply did not earn its context.

### Decision

- Deleted `docs/usage-automation.md` (never opened) and
  `tests/detection/README.md` (opened, no measurable benefit; its rules are
  enforced by `flake-detect.py`, `oracle.py` and `heuristics.sh`).
- Replaced `AGENTS.md` with the C condition: one line that points at the gate.
- Kept `README.md` as human-facing documentation. Strictly, it is part of A's
  larger set and also failed the A-vs-B delta; it is not auto-loaded and was
  kept because it serves human readers, not because it earned agent context.
- The sync-order warning is gone from the root instructions. `bin/update-flake`
  still prints the reverse-sync step when it refreshes a lock; this is the
  residual risk the task did not exercise.

### Discarded attempts

Two earlier runs were discarded before the final one. The first leaked the
condition in the setup commit message and the worktree path. The second let an
agent recover deleted docs from `HEAD~1`. A third setup omitted the
ignored-but-tracked `devbox.d/playwright-chromium-deps/result` symlink, which
made agents remove an unrelated skipped-list entry. The final run used
separate single-commit repositories, neutral paths and force-added ignored
files; the baseline failed only the yogurt contract.

## 4. Recurring failure modes turned into checks

| Failure mode | Check |
|---|---|
| A hard-coded count goes stale | `bin/repo-stats` + `tests/repo-stats.sh` |
| A fetch loses its hash or gains a placeholder | `tests/flake-conventions.sh` |
| A doc links to a file that no longer exists | `tests/docs-links.sh` |
| A package directory is neither enabled nor skipped | `tests/flake-conventions.sh` |
| A flake bump loses its detection contract | `tests/detection/run.sh` + `tests/detection/oracle.py` |
| A version is written in the wrong spelling | `tests/update/version-spelling.sh` |
| A hash goes into the wrong attribute | `tests/update/hash-resolution.sh` |

The final gate is `bash tests/run-checks.sh`; the pre-commit hook and CI run
the same script.
