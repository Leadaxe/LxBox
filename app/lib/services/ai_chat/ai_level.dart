/// Уровень бота: какая модель отвечает. Выше — умнее и дороже для лимита.
enum AiLevel {
  low,
  medium,
  high;

  static AiLevel parse(Object? name) => values.firstWhere(
        (l) => l.name == name,
        orElse: () => high,
      );
}
