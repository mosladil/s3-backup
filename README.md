# S3 Backup

A native macOS app (SwiftUI) that backs up your folders and files to Amazon S3, Cloudflare R2 or any S3-compatible storage with [restic](https://restic.net), on a schedule, from the menu bar.

![S3 Backup overview](docs/screenshot-overview.png)

## The problem

Time Machine needs a disk next to your Mac, and iCloud Drive or Dropbox sync files rather than keep versioned backups. Cheap object storage such as Cloudflare R2 or S3 is a good off-site target, and restic is an excellent, encrypted, deduplicating backup tool for it. But restic is a command-line program: you have to write scripts, put credentials in environment variables or files, set up launchd jobs, and remember the commands to find and restore a file. Most people never get that far, or the script quietly stops working.

## How S3 Backup solves it

- **One window instead of scripts.** Paste the bucket's S3 URL and keys, set a repository password, and click *Initialize*. The app runs `restic init`, `backup`, `snapshots`, `ls` and `restore` for you.
- **Your choice of what and how often.** Add folders or single files. Each one has its own interval (hourly, every 6 hours, daily, weekly) and its own exclude patterns, and gets its own snapshots, all in one shared repository, so identical data is stored only once.
- **Encrypted end to end.** restic encrypts everything before it leaves the Mac. The storage provider only sees encrypted blobs. Keys and the password stay on the Mac, protected by the Secure Enclave and Touch ID, never in a plain settings file.
- **Runs quietly in the background.** It opens at login without a window, lives in the menu bar (the Dock icon can be hidden), catches up after the Mac wakes, and retries failed runs.
- **Easy to check and restore.** Live progress, a history of every run, a list of snapshots per folder, and a file browser for each snapshot: pick files or folders and restore them where you want.

## Screenshots

![Sources](docs/screenshot-sources.png)

*Sources: folders and files, each with its own interval and exclude patterns.*

![Snapshots](docs/screenshot-snapshots.png)

*Snapshots: browse any snapshot and restore selected files or folders.*

## What storage costs

S3 Backup works with any S3-compatible service. List prices for the standard storage class, checked on 10 December 2026, in USD. Prices change, so check the linked pages before you choose.

| | Cloudflare R2 | Google Cloud Storage | Amazon S3 |
|---|---|---|---|
| Storage per GB-month | $0.0185 | $0.020 (single region) | $0.023 (us-east-1, first 50 TB) |
| Writes (PUT, LIST) | $4.50 per million | $5.00 per million | $5.00 per million |
| Reads (GET) | $0.36 per million | $0.40 per million | $0.40 per million |
| Download to the internet (restore) | free | $0.12 per GB | $0.09 per GB (first 100 GB/month free) |
| Free every month | 10 GB storage, 1 M writes, 10 M reads | 5 GB storage, 5,000 writes, 50,000 reads (US regions only) | none (new accounts get up to $200 in credits) |

Example: backing up 500 GB costs about $9 a month on R2, $10 on Google and $11.50 on Amazon. Restoring all 500 GB once is free on R2, about $36 on Amazon and about $60 on Google.

Notes: R2 raised Standard storage from $0.015 to $0.0185 per GB-month; existing pay-as-you-go accounts keep $0.015 until 15 March 2027. Google Cloud Storage is used through its S3-compatible XML API with HMAC keys (endpoint `https://storage.googleapis.com`). European regions can cost slightly more on Google and Amazon.

Sources: [Cloudflare R2 pricing](https://developers.cloudflare.com/r2/pricing/), [Google Cloud Storage pricing](https://cloud.google.com/storage/pricing), [Amazon S3 pricing](https://aws.amazon.com/s3/pricing/).

## Features

- **Sources**: add folders, turn each on or off, set its own backup interval and exclude patterns. Each folder is backed up in its own restic run and tagged `src-<id>`, all into one shared repository, so deduplication works across folders.
- **Storage**: any S3-compatible endpoint URL. For Cloudflare R2 paste the bucket's S3 API URL (EU jurisdiction included); region defaults to `auto` for R2 and `us-east-1` for AWS.
- **Secrets behind Touch ID**: access key ID, secret access key and the restic repository password are encrypted with a Secure Enclave key; one Touch ID (or login password) per launch unlocks them.
- **Repository**: check the connection and run `restic init` from the app.
- **Scheduled backups**: per folder, hourly, every 6 hours, daily or weekly while the app runs. Due folders are queued and run one after another. Failed runs retry after 15 minutes. The app stays in the menu bar when the window closes, and can open at login.
- **Dock and menu bar**: Settings > App shows or hides the Dock icon and the menu bar icon (at least one stays on). Opened at login, the app starts in the background without a window; opening it again from Finder or Spotlight shows the window.
- **Status and history**: live progress, the last 300 runs, and the repository's snapshots filtered by folder.
- **Browse and restore**: double-click a snapshot to browse it folder by folder, then restore selected files or everything into a folder you choose (`restic restore --include`). Files keep their original path under that folder.

## Requirements

- macOS 26 (Tahoe) and Xcode 26 (Swift 6.2 toolchain)
- restic: `brew install restic`

## Build and run

```bash
./scripts/build-app.sh          # builds "build/S3 Backup.app" (release)
open "build/S3 Backup.app"
```

For development, open `Package.swift` in Xcode and run the `S3Backup` scheme, or `swift run`.

To see the app with fictional sample data (for screenshots or demos), start it in demo mode:

```bash
open -n "build/S3 Backup.app" --args --demo   # or: S3BACKUP_DEMO=1 swift run
```

Demo mode never reads or writes your settings, history, keys or Keychain, never runs restic and starts no backups (Back Up Now does nothing), and keeps its preferences apart from the real ones.

## App icon

- The mascot is a squirrel holding an acorn. The source is `Icon/AppIcon.icon` (Icon Composer, Liquid Glass layers: acorn, body, tail).
- With Xcode installed, `build-app.sh` compiles it with `tools/make_icon.sh` into `Resources/Assets.car`; `tools/icon_review.sh` renders every look.
- Without Xcode, `build-app.sh` renders the flat `design/icon/AppIcon-flat.svg` into `Resources/AppIcon.icns` (`tools/svg_to_icns.swift`).
- The menu bar shows an acorn template glyph (`MenuBarGlyph.swift`): outline when idle, dashed while backing up, a dot after warnings, a cross after a failure.

## How it works

- Settings and history: `~/Library/Application Support/S3Backup/state.json`
- Secrets: `~/Library/Application Support/S3Backup/credentials.sealed` (`SecretStore.swift`). A P-256 key made in the Secure Enclave with `.userPresence` encrypts them (ECDH + HKDF-SHA256 + AES-GCM); only this Mac's Secure Enclave can use it, after Touch ID or the login password. Saving needs no Touch ID. The app unlocks once at launch and keeps the secrets in memory, so scheduled backups don't ask again; if Touch ID is cancelled, backups wait until you unlock from Overview or Settings. The file can't be moved to another Mac: enter the keys again there. The old login Keychain item is moved into the file and deleted on first launch; Macs without a Secure Enclave keep using it.
- Each backup runs `restic backup --json --exclude-caches --tag s3backup-app --tag src-<id> <folder>` with `RESTIC_REPOSITORY=s3:https://<endpoint>/<bucket>/<folder>` and the keys in the environment.
- Exit code 3 (some files unreadable) is shown as "Completed with warnings".

## Known limits

- The app is not sandboxed, so it can run restic and read any folder you add. Folders such as Desktop or Documents trigger a macOS privacy prompt; for broad backups give the app Full Disk Access.
- Run `./scripts/create-signing-identity.sh` once. It creates a local self-signed signing identity, and `build-app.sh` then signs every build with it. (This only matters on Macs without a Secure Enclave, where the login Keychain is still used; the Touch ID file doesn't depend on the signature.)
- No retention (`restic forget --prune`) or notifications yet.
- Built without Xcode: `@ViewState` (ToolchainCompat.swift) stands in for `@State`, whose macro plugin ships only with Xcode.

## Author

Miroslav Osladil <mosladil@gmail.com>. Bundle ID `cz.osladil.S3Backup`.
