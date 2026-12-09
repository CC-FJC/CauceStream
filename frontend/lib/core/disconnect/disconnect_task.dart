/// Tarea de fondo del servicio de Alertas de Desconexion.
///
/// Corre en el isolate del servicio en primer plano de
/// flutter_foreground_task (con la app en primer o segundo plano):
/// sondea el inventario cada 10 s (el backend marca offline tras
/// 30 s sin heartbeats), difa contra la linea base y notifica SOLO
/// las transiciones online->offline. Un sondeo fallido (servidor
/// caido, LAN inaccesible, token caducado) nunca muta la linea
/// base ni notifica: no hay ola de falsos "todos desconectados" y
/// los equipos que cayeron durante el corte notifican en cuanto
/// el sondeo reanuda.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import '../config/api_config.dart';
import '../network/api_client.dart';
import '../../services/device_service.dart';
import '../../session/token_storage.dart';
import 'disconnect_notifier.dart';
import 'offline_transitions.dart';

/// Punto de entrada del handler para el isolate de background:
/// top-level obligatorio para que el arbol AOT lo conserve.
@pragma('vm:entry-point')
void disconnectTaskStartCallback() {
  FlutterForegroundTask.setTaskHandler(DisconnectTaskHandler());
}

class DisconnectTaskHandler extends TaskHandler {
  DeviceService? _service;
  final DisconnectNotifier _notifier = DisconnectNotifier();

  /// Linea base del diff: `{device_uid: isOnline}` del ULTIMO
  /// sondeo exitoso. Arranca vacia: el primer sondeo fija la
  /// base y no notifica (lo ya desconectado no es evento).
  Map<String, bool> _baseline = {};

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    // Cada arranque (toggle, apertura de app, conmutacion de
    // servidor) captura la URL activa y el token vigentes.
    final token = await TokenStorage().readToken();
    final client = ApiClient(baseUrl: ApiConfig.apiBaseUrl);
    client.accessToken = token;
    _service = DeviceService(client: client);
    await _notifier.initialize();
    await _poll();
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    _poll();
  }

  Future<void> _poll() async {
    final service = _service;
    if (service == null) return;
    try {
      final devices = await service.listDevices();
      final current = <String, bool>{
        for (final d in devices) d.deviceUid: d.isOnline,
      };
      final offlineUids = offlineTransitions(_baseline, current).toSet();
      for (final device in devices) {
        if (offlineUids.contains(device.deviceUid)) {
          await _notifier.notifyDisconnected(
            deviceId: device.id,
            deviceName: device.name,
          );
        }
      }
      _baseline = current;
    } catch (e) {
      // Sondeo fallido: la linea base no se toca y no se notifica.
      debugPrint('[Cauce] alertas: sondeo fallido ($e)');
    }
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    _service = null;
    _baseline = const {};
  }
}
