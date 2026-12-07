# update-flake detection test

An offline test for the version detection in `bin/update-flake`. The script is
run against a throwaway "devbox global" directory with a fake `gh`, `devbox`
and `curl` on `PATH`, so it touches no network and always produces the same
table. The table is compared with the contract in `expected.tsv`.

```bash
tests/detection/run.sh          # --keep leaves the work directory behind
```

| File | What it is |
|---|---|
| `expected.tsv` | the contract: one row per enabled flake |
| `expected-skipped.txt` | the flake directories not enabled in `devbox.json` |
| `fixtures/` | the recorded upstream data (releases, tags, manifests) |
| `oracle.py` | an independent implementation of the "newest version in a line" rule |
| `heuristics.sh` | regression test for the shapes a wrong answer would hide |
| `capture-fixtures.py` | refreshes `fixtures/` from the live GitHub API |
| `trim-fixtures.py` | trims the recorded data to the tracked lines and their decoys |
| `fakebin/` | the fake `gh`, `devbox` and `curl` the test runs with |

## Disabling a package

`bin/disable-package <name>` comments the entry out of `devbox.json`, drops
the row from `expected.tsv` and adds the name to `expected-skipped.txt`.
`tests/disable-package.sh` checks all three edits.

## Bumping a flake

`bin/update-flake <name>` changes the installed version, which the contract
records. Refresh the affected fixture and contract row in the same change:

```bash
bin/refresh-detection <name>            # one flake
bin/refresh-detection --changed         # every changed flake
bin/refresh-detection --no-capture ...  # fixture already refreshed
```

The tool refreshes the fixture from GitHub, computes the latest version with
`oracle.py`, rewrites the flake's row in `expected.tsv`, then runs the oracle
and `tests/detection/run.sh`; it restores the contract if either disagrees.

## Refreshing all fixtures

```bash
python3 tests/detection/capture-fixtures.py    # needs an authenticated gh
python3 tests/detection/trim-fixtures.py
python3 tests/detection/oracle.py              # re-checks the contract
```

`oracle.py` prints the newest version per line computed from the freshly
recorded data. When it disagrees with `expected.tsv`, upstream published
something new: either update the contract or revert the fixture.
