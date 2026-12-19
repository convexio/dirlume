# Dirlume — Agent & Engineering Notes

**Dirlume** (`de.convexio.dirlume`, MIT) is Convexio's native macOS disk explorer,
developer/application cache recognizer, exact-content duplicate finder, Spotlight
Search Privacy advisor, and Time Machine exclusion manager.

## Scope & Product Boundaries

- **Local-only workstation utility:** Zero telemetry, zero network dependency,
  no root privileges, no privileged helper, no permanent deletion (all cleanup
  goes through same-volume staged capture + native Trash with recovery journal).
- **Backup boundary with Seponio:** Dirlume audits and toggles **Time Machine**
  exclusions (`CSBackupIsItemExcluded` / `CSBackupSetItemExcluded` + `tmutil`),
  which are automatically respected by Seponio (`exclude_macos_backup = true` /
  `restic --exclude-macos-backup`). All restic policy evaluation, repository
  inspection, and backup coverage auditing belong in `convexio/seponio` — do not
  re-add restic or Go dependencies here.

## Local Verification

```sh
mise run check           # Full local gate: check:docs + lint + test
mise run check:docs      # Documentation, brand spelling, and metadata hygiene
mise run lint            # gitleaks, Forgejo workflow lint, and public-hygiene checks
mise run test            # Calls ./scripts/verify.sh on macOS 15+
./scripts/verify.sh      # C ASan/UBSan/TSan safety, Swift tests, CLI & Python bytecode checks
./scripts/build-app.sh   # Release build + ad-hoc/Developer ID signed .build/Dirlume.app
```

## Repository Conventions

- Minimum deployment target: **macOS 15.0** (`Package.swift`, `App/Info.plist`).
- Bundle ID: **`de.convexio.dirlume`**.
- Hooks: managed via `hk.pkl` (`ops/ci-kit/hk/base.pkl`).
- Mirror: `main` and tags mirror automatically to `github.com/convexio/dirlume`.
