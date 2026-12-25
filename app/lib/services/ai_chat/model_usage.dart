/// Запросы к своей модели и потраченные токены.
typedef AiUsed = ({int requests, int tokens});

const kAiNothingUsed = (requests: 0, tokens: 0);

/// Расход своей модели: сегодня по каждой модели и в текущем разговоре.
/// Прошлые дни не хранятся.
class AiModelUsage {
  const AiModelUsage({
    this.day = '',
    this.models = const {},
    this.conversation = '',
    this.talk = kAiNothingUsed,
  });

  /// День по часам телефона.
  final String day;
  final Map<String, AiUsed> models;
  final String conversation;
  final AiUsed talk;

  static String dayOf(DateTime t) {
    final l = t.toLocal();
    return '${l.year}-${l.month}-${l.day}';
  }

  static AiUsed _sum(AiUsed a, AiUsed b) =>
      (requests: a.requests + b.requests, tokens: a.tokens + b.tokens);

  /// Сегодня по моделям; настал другой день — пусто.
  Map<String, AiUsed> modelsOn(DateTime now) =>
      day == dayOf(now) ? models : const {};

  AiUsed totalOn(DateTime now) =>
      modelsOn(now).values.fold(kAiNothingUsed, _sum);

  AiUsed inConversation(String id) =>
      conversation == id ? talk : kAiNothingUsed;

  /// Ещё [requests] запросов. [from] — чей он, [current] — разговор на экране:
  /// «Проверить» и брошенный разговор идут только в «Сегодня».
  AiModelUsage plus(
    String model,
    int tokens, {
    required DateTime now,
    required String? from,
    required String current,
    int requests = 1,
  }) {
    final one = (requests: requests, tokens: tokens);
    final today = modelsOn(now);
    return AiModelUsage(
      day: dayOf(now),
      models: {...today, model: _sum(today[model] ?? kAiNothingUsed, one)},
      conversation: current,
      talk: from == current
          ? _sum(inConversation(current), one)
          : inConversation(current),
    );
  }

  static List<int> _pair(AiUsed u) => [u.requests, u.tokens];

  static AiUsed? _used(Object? j) => switch (j) {
        [final int r, final int t] => (requests: r, tokens: t),
        _ => null,
      };

  Map<String, Object?> toJson() => {
        'day': day,
        'models': {for (final e in models.entries) e.key: _pair(e.value)},
        'conversation': conversation,
        'talk': _pair(talk),
      };

  factory AiModelUsage.fromJson(Object? j) {
    if (j is! Map) return const AiModelUsage();
    return AiModelUsage(
      day: '${j['day'] ?? ''}',
      models: {
        if (j['models'] case final Map m)
          for (final e in m.entries) '${e.key}': ?_used(e.value),
      },
      conversation: '${j['conversation'] ?? ''}',
      talk: _used(j['talk']) ?? kAiNothingUsed,
    );
  }
}
