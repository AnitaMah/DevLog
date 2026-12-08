# DevLog

[![CI](https://github.com/AnitaMah/DevLog/actions/workflows/ci.yml/badge.svg)](https://github.com/AnitaMah/DevLog/actions/workflows/ci.yml)

A private, offline knowledge base for programming guides, your own projects and imported AI chats. It is built with Flutter for Windows, macOS and Linux. Data is stored locally in encrypted Hive boxes, and every user has their own password-protected account.

## Features

**Notes & guides**
- Modules and submodules for topics, e.g. *C Basics → Pointers*
- Note editor with autosave, undo/redo, tags and file attachments
- Search across module titles and note titles, content and tags, backed by an in-memory index
- Quick capture: an idea typed in one line goes straight into an *Inbox* module

**Projects**
- Track your own projects with a status, a repository link and a task checklist that can be reordered
- Shows the completion percentage for each project

**Import**
- **Code folders**: each text file becomes a note, tagged by its extension. `.git`, `node_modules`, `build`, binary files and very large files are skipped
- **AI chats**: Gemini, Gemini Notebook and Claude exports (HTML/PDF) become notes tagged with the source AI
- **Backup / restore**: the whole knowledge base as versioned, validated JSON

**Accounts & security**
- Registration, login and a lock screen. A one-time recovery code is issued at sign-up
- Passwords hashed with PBKDF2-HMAC-SHA256 with a per-account salt. Content is encrypted with AES under a random per-account master key, which the password or the recovery code unwraps
- Failed logins slow down exponentially and then lock the account. The counter survives an app restart
- Login errors never reveal whether a username exists
- Imported images are checked before saving and have EXIF metadata removed; exports are sanitised

**Safety net**
- Imports are atomic: they are validated first, staged, and backed up before any existing data is replaced. An import that was interrupted is replayed on the next start
- An automatic backup is taken before destructive actions (import, clear all data, deleting a module that has content). The last 5 are kept

**Design**
- Dark "spatial / liquid glass" interface with a custom SVG icon set and the Inter font; light/dark theme is remembered

## Tech stack

| Area | Tools |
|---|---|
| UI | Flutter, `flutter_svg`, `google_fonts` |
| Storage | Hive (encrypted boxes, typed adapters via `hive_generator`), `flutter_secure_storage` |
| Security | `crypto` (PBKDF2, HMAC), key wrapping, lockout policy |
| Import | `file_picker`, `html`, `syncfusion_flutter_pdf`, `image` |
| Tests & CI | `flutter_test`, GitHub Actions: analyze, tests, coverage gate, OSV dependency scan, secret scan |
| Packaging | MSIX (Windows), AppImage (Linux), DMG (macOS) |

## Getting started

Requires the [Flutter SDK](https://docs.flutter.dev/get-started/install) (Dart ≥ 3.12).

```bash
flutter pub get
flutter run -d windows      # or: -d macos / -d linux
```

On first launch you create an account and are shown a recovery code. **Write it down**: it is the only way into your data if you forget the password.

## Tests

```bash
flutter test --coverage
dart run tool/check_coverage.dart    # fails below 80% for lib/database, 85% for lib/core
```

CI runs `flutter analyze`, the auth test suite, all tests with the coverage gate, a dependency vulnerability scan and a secret scan on every push.

After changing a model in `lib/models/`, regenerate the Hive adapters:

```bash
dart run build_runner build --delete-conflicting-outputs
```

## Project structure

```
lib/
├── main.dart          # startup guard, AuthGate, theme
├── core/              # auth service, password hashing, key wrap, lockout, recovery code, Result<T>
├── database/          # Hive boxes + repositories (modules, notes, accounts, backup, preferences, activity)
├── models/            # Module, Note, ProjectTask, AccountRecord, attachments (+ generated adapters)
├── screens/           # dashboard, notes, projects, tags, import, settings, note editor, auth/
├── layout/            # spatial shell, sidebar, home content
├── components/        # reusable widgets
├── helpers/           # imports, backups, export schema, search index, sanitising, demo content
└── theme/             # glass theme, colours, typography
test/                  # unit, repository, import-safety, session and widget tests
tool/                  # coverage gate
packaging/             # installer scripts per OS
```

## Documentation

- [Architecture](docs/architecture.md): layers, accounts and encryption, storage, import pipeline, export format
- [Packaging](packaging/README.md): building installers for Windows, Linux and macOS

## Author

Anita Makhovyk · [github.com/AnitaMah](https://github.com/AnitaMah)
