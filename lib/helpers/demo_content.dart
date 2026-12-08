import 'package:dev_log/database/database_helper.dart';
import 'package:dev_log/helpers/id_generator.dart';
import 'package:dev_log/models/module.dart';
import 'package:dev_log/models/project_task.dart';

/// Seeds the three modules, sample notes/tags, and example projects from
/// the Variant A (Terminal Dark + Spatial) mockup - "DevLog — UI (Варіант
/// А, Terminal Dark + Spatial)" - so the Liquid Glass redesign can be
/// visually compared against that HTML reference instead of an empty app.
///
/// A no-op if any of the three module titles already exist, so triggering
/// it again (it's wired to a Settings action) doesn't pile up duplicates.
Future<void> seedDemoContent() async {
  final existingTitles = DatabaseHelper.getRootModules().map((m) => m.title).toSet();
  if (existingTitles.contains(_flutterModuleTitle) ||
      existingTitles.contains(_backendModuleTitle) ||
      existingTitles.contains(_learningModuleTitle)) {
    return;
  }

  final now = DateTime.now();

  final flutterId = await _addModule(
    title: _flutterModuleTitle,
    iconName: 'code',
    description: 'DevLog client app',
    lastOpenedAt: now.subtract(const Duration(hours: 2)),
  );
  final backendId = await _addModule(
    title: _backendModuleTitle,
    iconName: 'database',
    description: 'DevLog sync/auth backend',
    lastOpenedAt: now.subtract(const Duration(days: 1)),
  );
  final learningId = await _addModule(
    title: _learningModuleTitle,
    iconName: 'book',
    description: 'Course notes and reading',
    lastOpenedAt: now.subtract(const Duration(days: 3)),
  );

  // --- Notes ---

  await _addNote(
    moduleId: flutterId,
    title: 'Рефакторинг стану редактора нотаток',
    content: 'Виніс автозбереження в окремий debounce-сервіс, тепер пише в '
        'Hive раз на 2 секунди.',
    tags: const ['flutter', 'ідея'],
    updatedAt: now.subtract(const Duration(hours: 2)),
  );
  await _addNote(
    moduleId: flutterId,
    title: 'Чернетка: offline-синхронізація',
    content: 'Ідея — черга операцій у Hive, флаш при появі мережі.',
    tags: const ['flutter', 'ідея', 'todo'],
    updatedAt: now.subtract(const Duration(hours: 4)),
  );
  await _addNote(
    moduleId: flutterId,
    title: 'Сніпет: debounce для автозбереження',
    content: 'Timer.periodic скасовується і перестворюється на кожну зміну, '
        'флаш через 2с бездіяльності.',
    tags: const ['flutter', 'сніпет'],
    updatedAt: now.subtract(const Duration(days: 2)),
  );
  await _addNote(
    moduleId: flutterId,
    title: 'TODO: винести SessionGuard у окремий пакет',
    content: 'Зараз залежить від лейауту додатку, варто зробити незалежним '
        'від SpatialShell.',
    tags: const ['flutter', 'todo'],
    updatedAt: now.subtract(const Duration(days: 4)),
  );
  await _addNote(
    moduleId: flutterId,
    title: 'Нотатка: анімація спатіал-шелу',
    content: 'Курсор-реактивне світло рахується від позиції вказівника у '
        'вікні, не від екрана.',
    tags: const ['flutter'],
    updatedAt: now.subtract(const Duration(days: 6)),
  );

  await _addNote(
    moduleId: backendId,
    title: 'Сніпет: ретраї для синку з API',
    content: 'exponential backoff, максимум 3 спроби, джиттер 200мс.',
    tags: const ['backend', 'сніпет'],
    updatedAt: now.subtract(const Duration(days: 1)),
  );
  await _addNote(
    moduleId: backendId,
    title: 'Баг: падає валідація токена на рефреші',
    content: 'Відтворюється, коли токен прострочений рівно на межі.',
    tags: const ['backend', 'баг'],
    updatedAt: now.subtract(const Duration(days: 1, hours: 2)),
  );
  await _addNote(
    moduleId: backendId,
    title: 'Ідея: кешування відповідей на клієнті',
    content: 'ETag + If-None-Match для списків нотаток, щоб не тягнути те ж '
        'саме щоразу.',
    tags: const ['backend', 'ідея'],
    updatedAt: now.subtract(const Duration(days: 3)),
  );
  await _addNote(
    moduleId: backendId,
    title: 'TODO: додати rate limiting на /auth/login',
    content: 'Поки нічого не стоїть між формою логіну і лічильником спроб.',
    tags: const ['backend', 'todo'],
    updatedAt: now.subtract(const Duration(days: 5)),
  );

  await _addNote(
    moduleId: learningId,
    title: 'Нотатки з лекції про Clean Architecture',
    content: 'Шари: domain, data, presentation. Залежності йдуть всередину.',
    tags: const ['ідея'],
    updatedAt: now.subtract(const Duration(days: 3)),
  );
  await _addNote(
    moduleId: learningId,
    title: 'Конспект: Dart ізоляти та async*',
    content: 'Isolate.spawn копіює пам\'ять, обмін лише через порти.',
    tags: const [],
    updatedAt: now.subtract(const Duration(days: 6)),
  );
  await _addNote(
    moduleId: learningId,
    title: 'Баг-патерни: null safety edge cases',
    content: 'late без ініціалізації падає лише при першому читанні, не при '
        'оголошенні.',
    tags: const ['баг'],
    updatedAt: now.subtract(const Duration(days: 8)),
  );

  // --- Projects ---

  await _addProject(
    parentId: flutterId,
    title: 'Імпорт нотаток з Obsidian',
    status: 'in_progress',
    deadline: _nextOccurrenceOf(month: 12, day: 15, from: now),
    tasks: [
      ProjectTask(title: 'Сканування папки та діф з наявними нотатками', done: true),
      ProjectTask(title: 'Екран попереднього перегляду: нові vs конфлікти', done: true),
      ProjectTask(title: 'Вибір дій для файлу: перезаписати / пропустити / злити', done: true),
      ProjectTask(title: 'Дедуплікація при повторному імпорті', done: true),
      ProjectTask(title: 'Збереження зображень і вкладень з .md-файлів'),
      ProjectTask(title: 'Перенесення тегів Obsidian у теги DevLog'),
      ProjectTask(title: 'Звіт після імпорту: скільки додано / пропущено'),
    ],
    updatedAt: now.subtract(const Duration(minutes: 20)),
  );
  await _addProject(
    parentId: backendId,
    title: 'Редизайн дашборду активності',
    status: 'in_progress',
    deadline: _nextOccurrenceOf(month: 2, day: 6, from: now),
    tasks: [
      ProjectTask(title: 'Зібрати вимоги до нового дашборду активності', done: true),
      ProjectTask(title: 'Спроєктувати ендпоінт агрегації подій'),
      ProjectTask(title: 'Додати пагінацію для стрічки активності'),
      ProjectTask(title: 'Кешувати агреговані дані на 5 хв'),
      ProjectTask(title: 'Юніт-тести для агрегатора'),
    ],
    updatedAt: now.subtract(const Duration(days: 2)),
  );
  await _addProject(
    parentId: flutterId,
    title: 'Шифрування сховища Hive',
    status: 'planning',
    deadline: null,
    tasks: [
      ProjectTask(title: 'Оцінити варіанти: HiveAesCipher vs кастомний шар шифрування'),
      ProjectTask(title: 'Додати ротацію ключів шифрування'),
      ProjectTask(title: 'Мігрувати існуючі бокси на новий ключ'),
      ProjectTask(title: 'Покрити тестами сценарій втрати ключа'),
    ],
    updatedAt: now.subtract(const Duration(days: 7)),
  );
  await _addProject(
    parentId: learningId,
    title: 'Налаштувати CI з перевіркою залежностей',
    status: 'done',
    deadline: null,
    tasks: [
      ProjectTask(title: 'Додати workflow для flutter analyze', done: true),
      ProjectTask(title: 'Додати workflow для flutter test', done: true),
      ProjectTask(title: 'Перевірка застарілих залежностей (pub outdated) у CI', done: true),
    ],
    updatedAt: now.subtract(const Duration(days: 10)),
  );
}

const _flutterModuleTitle = 'Flutter застосунок';
const _backendModuleTitle = 'Backend API';
const _learningModuleTitle = 'Навчання';

Future<String> _addModule({
  required String title,
  required String iconName,
  required String description,
  DateTime? lastOpenedAt,
}) async {
  final id = generateId();
  await DatabaseHelper.addModule(Module(
    id: id,
    title: title,
    iconName: iconName,
    description: description,
    lastOpenedAt: lastOpenedAt,
  ));
  return id;
}

Future<void> _addNote({
  required String moduleId,
  required String title,
  required String content,
  required List<String> tags,
  required DateTime updatedAt,
}) async {
  final note = await DatabaseHelper.addNote(moduleId, title: title, content: content, tags: tags);
  note.updatedAt = updatedAt;
  await note.save();
}

Future<void> _addProject({
  required String parentId,
  required String title,
  required String status,
  required DateTime? deadline,
  required List<ProjectTask> tasks,
  required DateTime updatedAt,
}) async {
  final id = generateId();
  await DatabaseHelper.addModule(Module(
    id: id,
    title: title,
    parentId: parentId,
    isProject: true,
    status: status,
    deadline: deadline,
    tasks: tasks,
    updatedAt: updatedAt,
  ));
}

/// The next [month]/[day] at-or-after [from] - this year if it hasn't
/// passed yet, otherwise next year. Keeps the seeded project deadlines
/// looking current (future, not stale) however long it's been since this
/// file's dates were written, without tying them to a hardcoded year.
DateTime _nextOccurrenceOf({required int month, required int day, required DateTime from}) {
  final candidate = DateTime(from.year, month, day);
  return candidate.isBefore(DateTime(from.year, from.month, from.day))
      ? DateTime(from.year + 1, month, day)
      : candidate;
}
