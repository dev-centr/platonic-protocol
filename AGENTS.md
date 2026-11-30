# Platonic Protocol -- agent notes

- **Repo:** `dev-centr/platonic-protocol` (local-only until a GitHub remote is created).
- **Library module:** `platonic`. **CLI binary:** `platonic`.
- **Scope spelling:** `perUser` / `perMachine`, matching `install-coordinator`. Do not invent `user` / `machine` keys in descriptor, manifest, or plan JSON.
- **Execution boundary:** the resolver never runs an install. It prints a plan. Install Coordinator (or a person) is the executor.
- **Verification:** fail closed on a missing entry `sha256`, a missing manifest pin or sidecar, or an unverified source, unless `--allow-unsigned-dev` is passed for local testing.
- **Help:** `help.sdl` is the only help text. ProHelp intercepts `?`, `help`, `-h`, and `--help`.
- **Line endings:** UTF-8, no BOM, LF. Manifest pins hash LF-normalized file bytes.
