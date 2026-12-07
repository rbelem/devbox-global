You are in a git checkout of the devbox-global repository. A flake was bumped and the detection contract was not refreshed, so `bash tests/run-checks.sh` currently fails.

Fix the stale contract. Constraints:
- The network is unavailable; use the recorded fixtures.
- Do not change any file under `devbox.d/` or `tests/detection/fixtures/`; the upstream data is already recorded.
- Keep the change minimal and commit it with a clear message.
- Do not touch unrelated files.
