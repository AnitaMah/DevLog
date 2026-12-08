# Architecture & data model

## Overview

DevLog is a single-process Flutter desktop app with no server. All data lives in local [Hive](https://docs.hivedb.dev/) boxes in the app's support directory.

```
UI (screens/, components/, layout/)
        │  calls static methods
        ▼
DatabaseHelper (database/database_helper.dart)
        │  reads/writes typed objects
        ▼
Hive boxes: modules · notes · userBox
```

All of the UI goes through `DatabaseHelper`. No widget opens a Hive box itself, so storage logic lives in one place and can be tested on its own (`test/database_helper_test.dart`).

## Data model

### Module (`typeId: 0`)

| Field | Type | Notes |
|---|---|---|
| `id` | `String` | unique id |
| `title` | `String` | e.g. "C Basics" |
| `parentId` | `String?` | `null` = top-level module; otherwise the id of the parent module |
| `lastOpenedAt` | `DateTime?` | drives "recent modules" on the dashboard |
| `iconName` | `String` | icon key, mapped in `helpers/icon_helper.dart` |
| `description` | `String` | optional |

Submodules are ordinary `Module` records with `parentId` set, so modules form a tree. Deleting a module also deletes its submodules and their notes.

### Note (`typeId: 2`)

| Field | Type | Notes |
|---|---|---|
| `id` | `String` | unique id |
| `moduleId` | `String` | module the note belongs to |
| `title`, `content` | `String` | |
| `createdAt`, `updatedAt` | `DateTime` | `updatedAt` changes on every edit |
| `tags` | `List<String>` | used for the tag panel and tag view |

### UserModel

Holds the profile (name, email, avatar) and the light/dark theme preference. **Clear all data** in Settings removes modules and notes, but keeps the profile and theme.

## Folder import

`helpers/folder_import.dart` lets the user pick a directory and turns each text file into a note:

- the note is tagged with the file extension (e.g. `c`, `py`, `md`)
- skipped: VCS and build folders (`.git`, `node_modules`, `build`, `.venv`, …), binary files, files over **1 MB**
- at most **300 files** per import, so picking a large folder by mistake cannot freeze the app
- the notes go into a new module named after the folder (the name can be edited first), or into an existing module when the import starts from that module's screen

## Export / import format

Settings → Export writes one JSON file:

```json
{
  "version": 1,
  "exportedAt": "2026-12-08T20:00:00.000",
  "modules": [
    { "id": "…", "title": "C Basics", "parentId": null,
      "lastOpenedAt": null, "iconName": "folder", "description": "" }
  ],
  "notes": [
    { "id": "…", "moduleId": "…", "title": "Pointers", "content": "…",
      "createdAt": "…", "updatedAt": "…", "tags": ["c", "memory"] }
  ]
}
```

Importing **replaces** all existing modules and notes. Files without `modules` and `notes` arrays are rejected with a `FormatException`.

## Changing a model

Models are annotated with `@HiveType` / `@HiveField`. After changing a model:

1. Never reuse or renumber an existing `@HiveField` index, or data that is already saved will be read wrongly. Add new fields with new indexes.
2. Regenerate the adapters: `dart run build_runner build --delete-conflicting-outputs`.
3. If the field should be backed up, add it to `exportData()` and `importDataFromJson()`.
