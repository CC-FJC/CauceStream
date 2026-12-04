/// Modelos del Control Maestro de Sala (POST/GET /api/room/power).
///
/// Reflejan los esquemas `RoomPowerAccepted`, `MasterDeviceResult` y
/// `RoomPowerStatus` del backend (app/schemas/room.py). La semantica:
/// el 202 del POST confirma que el JOB fue lanzado (verifica antes el
/// PIN del operador); el resultado real por dispositivo se consulta
/// con el GET mientras el job corre. Ver backend/docs/room_master.md.
library;

/// Accion maestra sobre toda la sala.
enum RoomPowerAction {
  /// Encender todos los dispositivos del inventario.
  on,

  /// Apagar todos los dispositivos del inventario.
  off;

  /// Valor que viaja en el cuerpo del POST: {"action": "on"|"off"}.
  String get wireName => name;

  /// Parsea el valor del contrato; lanza FormatException con
  /// cualquier otra cosa (respuestas corruptas no pasan silenciosas).
  static RoomPowerAction parse(String raw) {
    switch (raw) {
      case 'on':
        return RoomPowerAction.on;
      case 'off':
        return RoomPowerAction.off;
      default:
        throw FormatException('Accion de sala invalida: "$raw".');
    }
  }
}

/// Confirmacion del POST /room/power (202): el job maestro fue
/// aceptado y corre en segundo plano. NO significa que la sala este
/// encendida/apagada: el progreso se consulta con el GET.
class RoomPowerAccepted {
  const RoomPowerAccepted({
    required this.jobId,
    required this.action,
    required this.total,
  });

  final String jobId;
  final RoomPowerAction action;

  /// Dispositivos del inventario sobre los que corre la orden.
  final int total;

  factory RoomPowerAccepted.fromJson(Map<String, dynamic> json) =>
      RoomPowerAccepted(
        jobId: json['job_id'] as String,
        action: RoomPowerAction.parse(json['action'] as String),
        total: (json['total'] as num).toInt(),
      );
}

/// Resultado de la orden maestra sobre un dispositivo del informe.
class MasterDeviceResult {
  const MasterDeviceResult({
    required this.deviceUid,
    required this.name,
    required this.method,
    required this.executed,
    required this.success,
    required this.detail,
  });

  final String deviceUid;
  final String name;

  /// Controlador que corrio ("adb", "websocket", ...) o la causa del
  /// fallo de ejecucion ("no_channel", "timeout", "deadline").
  final String method;
  final bool executed;
  final bool success;
  final String detail;

  factory MasterDeviceResult.fromJson(Map<String, dynamic> json) =>
      MasterDeviceResult(
        deviceUid: json['device_uid'] as String,
        name: json['name'] as String,
        method: json['method'] as String,
        executed: json['executed'] as bool? ?? false,
        success: json['success'] as bool? ?? false,
        detail: json['detail'] as String? ?? '',
      );
}

/// Estado del job maestro (GET /room/power, 200): en curso, ultimo
/// terminado o "none" si nunca ha corrido (p. ej. tras reiniciar el
/// backend: el job vive en memoria del servidor, no en la BD).
class RoomPowerStatus {
  const RoomPowerStatus({
    required this.state,
    this.action,
    this.jobId,
    this.total = 0,
    this.succeeded = 0,
    this.failed = 0,
    this.results = const [],
  });

  /// "none" | "running" | "completed".
  final String state;
  final RoomPowerAction? action;
  final String? jobId;
  final int total;
  final int succeeded;
  final int failed;
  final List<MasterDeviceResult> results;

  bool get isRunning => state == 'running';
  bool get isCompleted => state == 'completed';

  factory RoomPowerStatus.fromJson(Map<String, dynamic> json) =>
      RoomPowerStatus(
        state: json['state'] as String,
        action: json['action'] == null
            ? null
            : RoomPowerAction.parse(json['action'] as String),
        jobId: json['job_id'] as String?,
        total: (json['total'] as num?)?.toInt() ?? 0,
        succeeded: (json['succeeded'] as num?)?.toInt() ?? 0,
        failed: (json['failed'] as num?)?.toInt() ?? 0,
        results: [
          for (final item in (json['results'] as List<dynamic>? ?? []))
            MasterDeviceResult.fromJson(item as Map<String, dynamic>),
        ],
      );

  /// Mensaje resumen para la UI: cuenta de exitos y fallos con los
  /// nombres de los dispositivos fallidos.
  String get summaryLabel {
    if (failed > 0) {
      final failedNames = results
          .where((r) => !r.success)
          .map((r) => r.name)
          .join(', ');
      return '$succeeded de $total ok; fallo: $failedNames';
    }
    return 'Completado: $succeeded de $total dispositivos';
  }
}
