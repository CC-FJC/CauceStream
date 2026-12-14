/// Controlador de la programacion de encendido/apagado de la sala
/// (ver backend/docs/schedules.md).
///
/// Estado de carga: [status] distingue "sin configurar" (GET 200 con
/// null) de los fallos; nada optimista: el visualizador del desplegable
/// maestro muestra lo ultimo confirmado por el servidor. [save] nunca
/// lanza: los fallos (400 de horas iguales, 422, 403, red) quedan en
/// [error] y devuelven false para que la hoja de edicion los mantenga
/// visibles sin cerrar.
library;

import 'package:flutter/foundation.dart';

import '../core/network/api_exception.dart';
import '../models/room_schedule.dart';
import '../services/room_service.dart';

enum ScheduleStatus { idle, loading, loaded, notConfigured, error }

class ScheduleController extends ChangeNotifier {
  ScheduleController({required RoomService service}) : _service = service;

  final RoomService _service;

  ScheduleStatus _status = ScheduleStatus.idle;
  ScheduleStatus get status => _status;

  /// Ultima programacion confirmada por el servidor (null si no hay
  /// o todavia no se ha cargado).
  RoomSchedule? _schedule;
  RoomSchedule? get schedule => _schedule;

  /// true mientras viaja el PUT: el boton de guardar no responde.
  bool _saving = false;
  bool get saving => _saving;

  /// Mensaje del ultimo fallo de carga o de guardado.
  String? _error;
  String? get error => _error;

  bool get isLoading => _status == ScheduleStatus.loading;

  /// Trae la programacion del servidor. Nunca lanza: en fallo conserva
  /// la ultima conocida y marca [status] error con mensaje.
  Future<void> refresh() async {
    if (isLoading) return;
    _status = ScheduleStatus.loading;
    notifyListeners();
    try {
      _schedule = await _service.getSchedule();
      _error = null;
      _status = _schedule == null
          ? ScheduleStatus.notConfigured
          : ScheduleStatus.loaded;
    } on ApiException catch (e) {
      // Se conserva la ultima programacion conocida: la UI sigue
      // mostrandola y el proximo refresco reintenta.
      _error = e.isAuthError
          ? 'No tienes permiso para ver la programacion de la sala.'
          : e.message;
      _status = ScheduleStatus.error;
    }
    notifyListeners();
  }

  /// Crea o reemplaza la programacion (PUT). Devuelve true con el
  /// estado ya reflejado; false deja el error en [error] para que la
  /// hoja lo muestre sin cerrar.
  Future<bool> save(RoomScheduleInput input) async {
    if (_saving) return false;
    _saving = true;
    _error = null;
    notifyListeners();
    try {
      _schedule = await _service.putSchedule(input);
      _status = ScheduleStatus.loaded;
      _saving = false;
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      _saving = false;
      _error = e.statusCode == 400
          ? 'Las horas de encendido y apagado no pueden ser iguales.'
          : e.isAuthError
          ? 'No tienes permiso para programar la sala.'
          : e.message;
      notifyListeners();
      return false;
    }
  }
}
