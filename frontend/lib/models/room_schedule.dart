/// Modelos de la programacion de encendido/apagado de la sala
/// (GET/PUT/PATCH /api/room/schedule).
///
/// Reflejan los esquemas `ScheduleUpsert`/`ScheduleOut` del backend
/// (app/schemas/schedule.py). Los horarios (`on_time`/`off_time`) son
/// HH:MM en hora local de la sala (CAUCE_TIMEZONE del servidor); los
/// dias siguen la numeracion de Python (0=lunes .. 6=domingo); las
/// proximas ejecuciones (`next_*_at`) llegan en UTC y la UI las
/// muestra en hora local del dispositivo (la sala opera en la misma
/// zona que sus pantallas). Ver backend/docs/schedules.md.
library;

class RoomScheduleInput {
  const RoomScheduleInput({
    required this.onTime,
    required this.offTime,
    required this.weekdays,
    this.enabled = true,
  });

  /// "HH:MM" de encendido (hora local de la sala).
  final String onTime;

  /// "HH:MM" de apagado (hora local de la sala).
  final String offTime;

  /// Dias activos: 0=lunes .. 6=domingo.
  final List<int> weekdays;

  /// false = la programacion existe pero el servidor no la dispara.
  final bool enabled;

  /// Cuerpo del PUT /api/room/schedule.
  Map<String, dynamic> toWire() => {
    'on_time': onTime,
    'off_time': offTime,
    'weekdays': weekdays,
    'enabled': enabled,
  };
}

class RoomSchedule {
  const RoomSchedule({
    required this.onTime,
    required this.offTime,
    required this.weekdays,
    required this.enabled,
    this.nextOnAt,
    this.nextOffAt,
  });

  final String onTime;
  final String offTime;
  final List<int> weekdays;
  final bool enabled;

  /// Proxima ejecucion del encendido (UTC); null si esta en pausa.
  final DateTime? nextOnAt;

  /// Proxima ejecucion del apagado (UTC); null si esta en pausa.
  final DateTime? nextOffAt;

  /// Letra de cada dia, en orden lunes..domingo (indices 0..6).
  static const List<String> dayLetters = [
    'L',
    'M',
    'X',
    'J',
    'V',
    'S',
    'D',
  ];

  /// Etiqueta compacta de los dias activos: "Todos los dias",
  /// "Lunes a viernes" o las iniciales ("L X V").
  String get daysLabel {
    final active = weekdays.toSet();
    if (active.length == 7) return 'Todos los dias';
    if (active.length == 5 &&
        active.containsAll(const [0, 1, 2, 3, 4])) {
      return 'Lunes a viernes';
    }
    return [
      for (var day = 0; day < 7; day++)
        if (active.contains(day)) dayLetters[day],
    ].join(' ');
  }

  factory RoomSchedule.fromJson(Map<String, dynamic> json) => RoomSchedule(
    onTime: json['on_time'] as String,
    offTime: json['off_time'] as String,
    weekdays: [
      for (final day in (json['weekdays'] as List<dynamic>? ?? []))
        (day as num).toInt(),
    ],
    enabled: json['enabled'] as bool? ?? true,
    nextOnAt: _parseInstant(json['next_on_at']),
    nextOffAt: _parseInstant(json['next_off_at']),
  );

  static DateTime? _parseInstant(Object? raw) =>
      raw == null ? null : DateTime.parse(raw as String);
}
