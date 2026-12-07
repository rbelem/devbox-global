# devbox-global

My personal development environment, kept as a package set rather than a pile
of dotfiles.

[Devbox](https://www.jetify.com/devbox/) resolves the environment from
`devbox.json`. Most packages come straight from the nixpkgs registry. The ones
that need patching, pinning or building differently live in `devbox.d/`, one
Nix derivation each, so every package is inspectable and reproducible instead
of implicit.

Run `bin/repo-stats` for the current counts. `bin/vet-flakes` checks every
derivation, and `bash tests/run-checks.sh` runs the whole gate.

## Why a derivation instead of a registry package

Most tools need nothing special. A few cases come up often enough to be worth a
file each.

**Upstream ships a prebuilt binary, not source.** `devbox.d/anydoc` wraps a CLI
whose core is a prebuilt napi-rs native module. The npm tarball and the
platform-specific `.node` addon are fetched separately, the addon is dropped
into the package directory where the napi loader looks for it, and
`autoPatchelf` fixes the glibc linkage. `devbox.d/docling` and
`devbox.d/playwright-cli` take the same shape.

**Upstream wants to manage its own install.** `devbox.d/blesh` installs
ble.sh, whose own updater would happily overwrite a Nix-managed tree. The
derivation writes a `_ble_base_package_type=nix` marker during
`installPhase`, so ble.sh's updater declines to run and points at the flake
instead.

**The artifact is rebuilt under you.** ble.sh also ships a nightly tarball, so
the pinned hash goes stale on a schedule that has nothing to do with the
package version. `bin/update-flake` tracks upstream releases, compares
versions and rotates the hash, and the flake comment records why the pin needs
refreshing in the first place.

There is a fourth, cheaper pattern: `devbox.d/playwright-chromium-deps` holds
a single `result` symlink pointing straight at a nix store path. When a
derivation is not worth writing, pinning the store path is enough.

## Adding a package

`docs/templates/cat-a-flake.nix` is the starting point for a new derivation.
It marks every per-bump edit point (version string, per-system asset name,
per-system SRI hash) and documents the hash-refresh trick: put a dummy literal
in, build, and paste the `got:` hash from the error.

Then enable it in `devbox.json` and record its detection contract with
`bin/refresh-detection <name>`. `bin/disable-package <name>` is the reverse
edit, and it updates the contract too.

## Using it

This is the global devbox profile, pulled with:

```sh
devbox global pull https://github.com/rbelem/devbox-global.git
```

`devbox.json` declares `env` and `shell` (an init hook plus the scripts
above), so the profile is self-contained. The unattended update pipeline is in
[`docs/usage-automation.md`](docs/usage-automation.md).
