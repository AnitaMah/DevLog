# Architecture

## Layers

```
Screens / layout / components        (Flutter widgets)
        │
        ▼
Repositories (lib/database/)         ModuleRepository · NoteRepository · AccountRepository
        │  return Result<T>          BackupRepository · PreferencesRepository · ActivityRepository
        ▼
HiveBoxes                            opens every box with the encryption cipher
        │
        ▼
Hive (encrypted, on disk)            modules · notes · noteDrafts · accounts · userBox · importStaging

Core (lib/core/)                     AuthService · PasswordHasher · KeyWrap · LockoutPolicy · RecoveryCode
```

- **Repositories** replaced the old static `DatabaseHelper`. They are built once in `Repositories` and passed into the classes that need them (`AuthService`, `SessionController`). Helpers that have no constructor use the shared instances.
- Repository methods return **`Result<T>`** (success or a typed failure), so the UI can show what went wrong.
- Module and note queries use **keyed indices** (`record_index.dart`), not full scans of `box.values`. Search runs on an in-memory **search index**.
- Ids are random **UUID v4**.

## Startup

`main.dart` catches errors during startup and records crashes (`crash_reporter.dart`, `crash_log.dart`). Then it opens the boxes, replays any interrupted import and shows the **AuthGate**. The gate leads to register, login or the lock screen. A **SessionGuard** sits above the navigator, so locking covers every screen.

## Accounts and encryption

| Piece | What it does |
|---|---|
| `PasswordHasher` | PBKDF2-HMAC-SHA256 with a fresh salt per use. It runs in an isolate so the UI does not freeze. Each record stores its own cost settings, so raising the defaults never breaks old accounts |
| Master key | A random 256-bit key per account, used to encrypt the content boxes (`HiveAesCipher`). It lives in memory only while signed in |
| `KeyWrap` | Wraps the master key under the password and, separately, under the recovery code (one-time pad from KDF output, then HMAC). A wrong secret is rejected cleanly |
| `RecoveryCode` | Shown once at registration: 160 bits in Crockford base32, grouped for writing down. Look-alike characters (O/0, I/L/1) are accepted |
| `LockoutPolicy` | The first few failures are free. After that the wait doubles each time (1 s up to 5 min), then the account locks for 30 min. The state is saved, so restarting the app does not reset it |

A forgotten password can be reset with the recovery code. The reset re-wraps the same master key, so no data has to be re-encrypted. On an account's first sign-in, existing content is migrated once to its master key: backup, re-encrypt, verify, then the old copy is deleted.

Login failures are deliberately coarse: an unknown username and a wrong password give the same error, so the login screen cannot be used to find out which usernames exist.

## Data model

- **Module**: a topic or a project. Submodules point to their parent with `parentId`. A project module also has `status` (default `in_progress`), an optional `repoUrl` and an ordered list of **ProjectTask**s. The completion percentage is calculated from the tasks.
- **Note**: belongs to a module. Has title, content, tags, attachments, created/updated time, and `aiSource` for imported chats. Drafts autosave to a separate `noteDrafts` box.
- **AccountRecord**: username, password hash, salts, KDF parameters, wrapped keys, lockout state.

When you change a model, never reuse or renumber an existing `@HiveField` index. Add new fields with new indexes and regenerate the adapters.

## Imports and backups

| Import | Notes |
|---|---|
| Code folder | One note per text file, tagged by extension. VCS/build folders, binary files and files over 1 MB are skipped, with a cap on the number of files |
| AI chats | Gemini, Gemini Notebook and Claude exports (`.html`, `.htm`, `.pdf`, up to 20 MB). Text is extracted and the note is tagged with the AI |
| Restore from JSON | Validated against `export_schema.dart` before anything is touched |

**A restore is atomic:**

1. Parse and validate the file. Limits: 32 MB of JSON, 50,000 records, 2 MB per note, and limits on tags and tasks. Any error names the exact field that failed.
2. Take an automatic backup of the current data.
3. Write the payload to the `importStaging` box and mark it pending.
4. Swap it into the live boxes, then clear the flag.
5. If the app dies in the middle, step 4 is replayed at the next start.

**Automatic backups** are taken before an import, before *Clear all data*, and before deleting a module that has content. The last 5 are kept in the app's documents folder. If the backup cannot be written, the delete does not happen.

## Export format

```json
{
  "version": 1,
  "exportedAt": "2026-12-08T20:00:00.000",
  "modules": [ { "id": "…", "title": "C Basics", "parentId": null,
                 "status": "in_progress", "repoUrl": null, "tasks": [] } ],
  "notes":   [ { "id": "…", "moduleId": "…", "title": "Pointers", "content": "…",
                 "tags": ["c"], "aiSource": null } ]
}
```

A file with a newer `version` than the app knows is rejected instead of being half-read.

## CI (`.github/workflows/ci.yml`)

`flutter analyze` → auth test suite → `flutter test --coverage` → coverage gate (`tool/check_coverage.dart`: at least 80% for `lib/database` and 85% for `lib/core`) → `pub outdated` → OSV-Scanner dependency scan → secret scan.
