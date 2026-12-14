/// Servicio del Control Maestro de Sala (encendido/apagado REAL de
/// todos los dispositivos del inventario). Ver
/// backend/docs/room_master.md: la orden ejecuta por dispositivo el
/// mismo camino que POST /api/devices/{uid}/power.
///
/// Contrato real (permiso `devices.control` + PIN del operador):
/// - POST /api/room/power   body {"action": "on"|"off", "pin": "NNNN"}
///   -> 202 {"job_id", "action", "total"}: el job maestro fue aceptado
///   y corre en segundo plano; NO garantiza que la sala este
///   encendida/apagada. El PIN incorrecto responde 400 y un job
///   en curso responde 409.
/// - GET /api/room/power
///   -> 200 {"state": "none"|"running"|"completed", "results": [...],
///   "succeeded", "failed", ...}: progreso del job en memoria del
///   servidor (nada se persiste en la BD).
/// - GET /api/room/schedule -> 200 con la programacion unica de sala
///   (o body `null` si no se ha configurado; permiso
///   `schedules.view`); PUT /api/room/schedule la crea o reemplaza
///   (permiso `schedules.manage`). Ver backend/docs/schedules.md.
library;

import '../core/config/api_config.dart';
import '../core/network/api_client.dart';
import '../models/room_power.dart';
import '../models/room_schedule.dart';

class RoomService {
  RoomService({required ApiClient client}) : _client = client;

  final ApiClient _client;

  /// Acepta la orden maestra de encendido o apagado de la sala.
  ///
  /// Devuelve la confirmacion del job (202): NO garantiza que la sala
  /// este encendida/apagada; el resultado por dispositivo se consulta
  /// con [getStatus]. Lanza `ApiException` 400 si el PIN no coincide,
  /// 409 si ya hay una orden en curso y 403 sin `devices.control`.
  Future<RoomPowerAccepted> setPower(
    RoomPowerAction action, {
    required String pin,
  }) async {
    final data = await _client.post(
      '${ApiConfig.roomPowerPath}/power',
      body: {'action': action.wireName, 'pin': pin},
    );
    return RoomPowerAccepted.fromJson(data as Map<String, dynamic>);
  }

  /// Progreso del job maestro en curso o del ultimo terminado
  /// (fuente de verdad del resultado tras un [setPower]).
  Future<RoomPowerStatus> getStatus() async {
    final data = await _client.get('${ApiConfig.roomPowerPath}/power');
    return RoomPowerStatus.fromJson(data as Map<String, dynamic>);
  }

  /// Programacion vigente de la sala; null (200 con body `null`)
  /// cuando todavia no se ha configurado ninguna.
  ///
  /// Requiere `schedules.view`; los `next_*_at` llegan en UTC y los
  /// muestreos de hora de pared (`on_time`/`off_time`) son hora local
  /// de la sala (CAUCE_TIMEZONE del servidor).
  Future<RoomSchedule?> getSchedule() async {
    final data = await _client.get(ApiConfig.roomSchedulePath);
    if (data == null) return null;
    return RoomSchedule.fromJson(data as Map<String, dynamic>);
  }

  /// Crea o reemplaza la programacion unica de la sala (PUT).
  ///
  /// Requiere `schedules.manage`. 400 si on_time y off_time
  /// coinciden; la respuesta es la programacion guardada con sus
  /// proximas ejecuciones ya recalculadas desde ahora.
  Future<RoomSchedule> putSchedule(RoomScheduleInput input) async {
    final data = await _client.put(
      ApiConfig.roomSchedulePath,
      body: input.toWire(),
    );
    return RoomSchedule.fromJson(data as Map<String, dynamic>);
  }
}
