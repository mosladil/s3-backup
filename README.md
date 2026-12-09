# S3 Backup

A native macOS 26 app (SwiftUI, Liquid Glass) that backs up folders to an S3 bucket with [restic](https://restic.net).

## Features (v0.1)

- **Sources**: add folders, turn each on or off, set its own backup interval and exclude patterns.
  Each folder is backed up in its own restic run and tagged `src-<id>`, all into one shared repository,
  so deduplication works across folders.
- **Storage**: any S3-compatible endpoint URL. For Cloudflare R2 paste the bucket's S3 API URL
  (EU jurisdiction included); region defaults to `auto` for R2 and `us-east-1` for AWS.
- **Secrets behind Touch ID**: access key ID, secret access key and the restic repository password are encrypted
  with a Secure Enclave key; one Touch ID (or login password) per launch unlocks them.
- **Repository**: check the connection and run `restic init` from the app.
- **Scheduled backups**: per folder, hourly, every 6 hours, daily or weekly while the app runs. Due folders are queued and run one after another. Failed runs retry after 15 minutes. The app stays in the menu bar when the window closes, and can open at login.
- **Dock and menu bar**: Settings > App shows or hides the Dock icon and the menu bar icon (at least one stays on).
  Opened at login, the app starts in the background without a window; opening it again from Finder or Spotlight shows the window.
- **Status and history**: live progress, the last 300 runs, and the repository's snapshots filtered by folder.
- **Browse and restore**: double-click a snapshot to browse it folder by folder, then restore selected
  files or everything into a folder you choose (`restic restore --include`). Files keep their original path
  under that folder.

## Requirements

- macOS 26 (Tahoe) and Xcode 26 (Swift 6.2 toolchain)
- restic: `brew install restic`

## Build and run

```bash
./scripts/build-app.sh          # builds "build/S3 Backup.app" (release, ad-hoc signed)
open "build/S3 Backup.app"
```

For development, open `Package.swift` in Xcode and run the `S3Backup` scheme, or `swift run`.

## App icon

- The mascot is a squirrel holding an acorn. The source is `Icon/AppIcon.icon` (Icon Composer, Liquid Glass layers: acorn, body, tail).
- With Xcode installed, `build-app.sh` compiles it with `tools/make_icon.sh` into `Resources/Assets.car`; `tools/icon_review.sh` renders every look.
- Without Xcode, `build-app.sh` renders the flat `design/icon/AppIcon-flat.svg` into `Resources/AppIcon.icns` (`tools/svg_to_icns.swift`).
- The menu bar shows an acorn template glyph (`MenuBarGlyph.swift`): outline when idle, dashed while backing up, a dot after warnings, a cross after a failure.

## How it works

- Settings and history: `~/Library/Application Support/S3Backup/state.json`
- Secrets: `~/Library/Application Support/S3Backup/credentials.sealed` (`SecretStore.swift`). A P-256 key made in
  the Secure Enclave with `.userPresence` encrypts them (ECDH + HKDF-SHA256 + AES-GCM); only this Mac's
  Secure Enclave can use it, after Touch ID or the login password. Saving needs no Touch ID. The app unlocks
  once at launch and keeps the secrets in memory, so scheduled backups don't ask again; if Touch ID is cancelled,
  backups wait until you unlock from Overview or Settings. The file can't be moved to another Mac: enter the keys again there.
  The old login Keychain item is moved into the file and deleted on first launch; Macs without a Secure Enclave keep using it.
- Each backup runs `restic backup --json --exclude-caches --tag s3backup-app --tag src-<id> <folder>` with
  `RESTIC_REPOSITORY=s3:https://<endpoint>/<bucket>/<folder>` and the keys in the environment.
- Exit code 3 (some files unreadable) is shown as "Completed with warnings".

## Known limits

- The app is not sandboxed, so it can run restic and read any folder you add. Folders such as
  Desktop or Documents trigger a macOS privacy prompt; for broad backups give the app Full Disk Access.
- Run `./scripts/create-signing-identity.sh` once. It creates a local self-signed signing identity, and
  `build-app.sh` then signs every build with it. (This only matters on Macs without a Secure Enclave,
  where the login Keychain is still used; the Touch ID file doesn't depend on the signature.)
- No retention (`restic forget --prune`) or notifications yet.
- Built without Xcode: `@ViewState` (ToolchainCompat.swift) stands in for `@State`, whose macro plugin ships only with Xcode.

## Author

Miroslav Osladil <mosladil@gmail.com>. Bundle ID `cz.osladil.S3Backup`.
