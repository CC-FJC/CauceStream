/// Controlador del Control Maestro de Sala (encendido/apagado REAL de
/// todos los dispositivos; ver backend/docs/room_master.md).
///
/// Estado: idle (nunca/ultima accion terminada) -> enviando (POST en
/// curso) -> aceptado (202: el job corre en el servidor, NO completado)
/// o error (fallo clasificado). Nada de estado optimista: la fuente de
/// verdad del resultado es el GET, expuesto en [status]; mientras el
/// job corre se sondea y [phase] queda en `running` hasta el final.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/network/api_exception.dart';
import '../models/room_power.dart';
import '../services/room_service.dart';

enum RoomPowerPhase { idle, sending, accepted, running, error }

class RoomController extends ChangeNotifier {
  RoomController({required RoomService service}) : _service = service;

  final RoomService _service;

  RoomPowerPhase _phase = RoomPowerPhase.idle;
  RoomPowerPhase get phase => _phase;

  /// Ultima accion aceptada por el servidor (202) o fallida.
  RoomPowerAction? _lastAction;
  RoomPowerAction? get lastAction => _lastAction;

  /// Mensaje de la ultima transicion (aceptacion, resumen o error).
  String? _message;
  String? get message => _message;

  /// Ultimo estado conocido del job maestro. Se conserva el anterior
  /// si un refresco falla.
  RoomPowerStatus? _status;
  RoomPowerStatus? get status => _status;

  /// Mientras el job corre se sondea el GET para refrescar el informe
  /// y detectar la completitud sin intervencion del operador.
  static const _pollInterval = Duration(seconds: 5);
  static const _maxPolls = 60; // Techo: 5 minutos de sondeo.
  Timer? _pollTimer;
  int _polls = 0;

  bool get isBusy =>
      _phase == RoomPowerPhase.sending || _phase == RoomPowerPhase.running;

  /// Dispara la orden maestra de encendido/apagado con el PIN del
  /// operador. Nunca lanza: los fallos (PIN incorrecto, orden en curso,
  /// sin permiso, red) se clasifican en [message] y [phase] (error).
  ///
  /// Con 202 pasa a `accepted` con un mensaje de "orden enviada"
  /// (nunca "sala encendida") y arranca el sondeo del GET: el job
  /// puede tardar hasta ~2 minutos (ADB, WOL, esperas de arranque).
  Future<void> setPower(RoomPowerAction action, {required String pin}) async {
    if (isBusy) return;
    _phase = RoomPowerPhase.sending;
    _message = null;
    notifyListeners();
    try {
      final accepted = await _service.setPower(action, pin: pin);
      _lastAction = action;
      _phase = RoomPowerPhase.accepted;
      _message =
          'Orden enviada: el ${action == RoomPowerAction.on ? 'encendido' : 'apagado'} '
          'de ${accepted.total} dispositivos corre en el servidor. '
          'Tarda unos segundos y se vera en la lista.';
      notifyListeners();
      await refreshStatus();
    } on ApiException catch (e) {
      _lastAction = action;
      _phase = RoomPowerPhase.error;
      _message = _messageFor(e);
      notifyListeners();
    }
  }

  /// Refresca el progreso del job. Nunca lanza; conserva el ultimo
  /// estado conocido en fallo.
  Future<void> refreshStatus() async {
    try {
      _status = await _service.getStatus();
    } on ApiException {
      // Intencionalmente silencioso: la UI sigue mostrando el ultimo
      // estado conocido; el proximo refresco reintenta.
    }
    _syncPhaseWithStatus();
    _syncPolling();
    notifyListeners();
  }

  /// El informe manda sobre la fase local: mientras el job corre la
  /// fase es `running` (venga de un 202 o de un refresco directo), y
  /// al completarse se publica el resumen (exitos, fallos con nombres)
  /// como mensaje final. Un job completado descubierto en idle (p.
  /// ej. al abrir la app) NO publica mensaje: es historia vieja.
  void _syncPhaseWithStatus() {
    final status = _status;
    if (status == null) return;
    if (status.isRunning && _phase != RoomPowerPhase.sending) {
      _phase = RoomPowerPhase.running;
      return;
    }
    if (status.isCompleted &&
        (_phase == RoomPowerPhase.accepted ||
            _phase == RoomPowerPhase.running)) {
      _phase = RoomPowerPhase.idle;
      _message = status.failed > 0
          ? 'Orden de sala terminada con fallos: ${status.summaryLabel}.'
          : 'Orden completada: ${status.succeeded} de ${status.total} '
              'dispositivos ${status.action == RoomPowerAction.on
                  ? 'encendidos' : 'apagados'} correctamente.';
    }
  }

  /// Arranca o detiene el sondeo segun el estado del job: si corre,
  /// se consulta cada [_pollInterval] hasta que termine (o hasta
  /// [_maxPolls] consultas, para no sondear para siempre).
  void _syncPolling() {
    final running = _status?.isRunning ?? false;
    if (running && _pollTimer == null) {
      _polls = 0;
      _pollTimer = Timer.periodic(_pollInterval, (_) async {
        _polls++;
        if (_polls >= _maxPolls) {
          _stopPolling();
          return;
        }
        await refreshStatus();
      });
    } else if (!running) {
      _stopPolling();
    }
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  @override
  void dispose() {
    _stopPolling();
    super.dispose();
  }

  String _messageFor(ApiException e) {
    if (e.statusCode == 400) {
      return 'El PIN no coincide con tu cuenta. Reintenta.';
    }
    if (e.statusCode == 409) {
      return 'Ya hay una orden maestra en curso; espera a que termine.';
    }
    if (e.isAuthError) {
      return 'No tienes permiso para controlar la sala.';
    }
    return e.message;
  }
}
