# DevLog (42 Guides)

A desktop knowledge base for programming notes. Organise what you learn into modules and submodules, tag notes, search everything and import whole code folders as notes. Built with Flutter for Windows, macOS and Linux, and stored locally with Hive.

> The app is shown as **"42 Guides"** inside the window; **DevLog** is the project/repository name.

## Features

- **Modules and submodules** – group notes by topic, e.g. *C Basics → Pointers*, with a custom icon and description per module
- **Note editor** – title, content and tags; notes record when they were created and last edited
- **Tags** – a "popular tags" panel and a view that lists every note with a given tag
- **Search** – module titles plus note titles, content and tags, from the sidebar
- **Dashboard** – recently opened modules and recently edited notes
- **Import a code folder** – each text file becomes a note, tagged by file extension. `.git`, `node_modules`, `build`, binary files and files over 1 MB are skipped, and one import is capped at 300 files
- **Backup** – export all modules and notes to a JSON file and import them again
- **Settings** – light/dark theme (remembered between launches), profile, clear all data

## Tech stack

| Area | Tools |
|---|---|
| UI | Flutter (Material), Font Awesome icons |
| Storage | Hive + `hive_generator` (typed boxes, generated adapters) |
| Files | `file_picker`, `path_provider`, `image_picker` (profile picture) |
| Tests | `flutter_test`: unit tests for the database layer, widget tests |
| Packaging | MSIX (Windows), AppImage (Linux), DMG (macOS) |

## Getting started

Requires the [Flutter SDK](https://docs.flutter.dev/get-started/install) (Dart ≥ 3.12).

```bash
flutter pub get
flutter run -d windows      # or: -d macos / -d linux
flutter test
```

After changing a model in `lib/models/`, regenerate the Hive adapters:

```bash
dart run build_runner build --delete-conflicting-outputs
```

## Project structure

```
lib/
├── main.dart              # app entry, theme switching
├── models/                # Module, Note, UserModel (+ generated *.g.dart adapters)
├── database/              # DatabaseHelper – all reads/writes, export/import
├── screens/               # dashboard, module details, note editor, tagged notes, settings
├── layout/                # sidebar + main content shell
├── components/            # reusable widgets (tiles, dialogs, panels, search bar …)
├── helpers/               # folder import, module actions, icon mapping
└── theme/                 # light/dark themes
test/                      # database and widget tests
packaging/                 # installer scripts per OS
```

## Documentation

- [Architecture & data model](docs/architecture.md): how the app is structured, how data is stored, and the export file format
- [Packaging](packaging/README.md): building installers for Windows, Linux and macOS

## Author

Anita Makhovyk · [github.com/AnitaMah](https://github.com/AnitaMah)
