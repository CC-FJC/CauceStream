/// Sondeo de conectividad con el servidor Cauce: alimenta el badge
/// LAN de los encabezados y del login. Distingue activo, apagado y
/// red inaccesible (ver [ServerHealth]).
///
/// Mismo ciclo de vida que [DevicesController]: un unico timer
/// compartido mientras la app esta en primer plano, pausado al pasar
/// a segundo plano (ahorro de bateria) y con un check puntual al
/// volver. El estado solo notifica cuando cambia; las comprobaciones
/// nunca se solapan y la interfaz nunca se bloquea (todo es async).
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/config/api_config.dart';
import '../services/connectivity_service.dart';

/// Estado del enlace con el servidor Cauce.
enum LanStatus {
  /// Comprobacion inicial en curso: neutro, sin afirmar conexion.
  checking,

  /// La API del servidor responde correctamente (health OK).
  active,

  /// El host RESPONDIO pero la API no esta sirviendo: puerto
  /// cerrado (connection refused), conexion cortada o respuesta
  /// que no cumple el contrato de salud. La maquina esta viva.
  off,

  /// Nadie respondio: sin ruta, DNS caido, timeout silencioso o
  /// tunel VPN (p. ej. Tailscale) sin salida al destino. Es lo que
  /// se ve al sondear la LAN de la sala desde otra red.
  unreachable,
}

class ConnectivityController extends ChangeNotifier
    with WidgetsBindingObserver {
  ConnectivityController({ConnectivityService? service, Duration? interval})
    : _service = service ?? ConnectivityService(),
      interval = interval ?? ApiConfig.connectivityCheckInterval {
    WidgetsBinding.instance.addObserver(this);
    // La URL activa queda en el log: si el badge cae en "Apagado" o
    // "Red Inaccesible", aqui se ve a que servidor se le sondea.
    debugPrint(
      '[Cauce] sondeo LAN contra ${ApiConfig.activeServerUrl}'
      '/api${ApiConfig.healthPath} cada '
      '${(interval ?? ApiConfig.connectivityCheckInterval).inSeconds}s',
    );
    // Comprobacion inicial inmediata; luego el sondeo periodico.
    unawaited(_tick());
    _startTimer();
  }

  final ConnectivityService _service;

  /// Intervalo entre comprobaciones (configurable por entorno).
  final Duration interval;

  LanStatus _status = LanStatus.checking;
  LanStatus get status => _status;

  bool _checking = false;
  Timer? _timer;
  bool _pollingWanted = true;

  /// Comprobacion periodica; idempotente y sin solapamientos.
  void _startTimer() {
    _timer ??= Timer.periodic(interval, (_) => unawaited(_tick()));
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  /// Una sola comprobacion en vuelo: si el timer vence mientras una
  /// peticion sigue abierta, se ignora esa vuelta.
  Future<void> _tick() async {
    if (_checking) return;
    _checking = true;
    final health = await _service.check();
    _checking = false;
    _update(switch (health) {
      ServerHealth.active => LanStatus.active,
      ServerHealth.off => LanStatus.off,
      ServerHealth.unreachable => LanStatus.unreachable,
    });
  }

  /// Comprobacion inmediata fuera del ciclo: se usa tras un cambio
  /// de servidor para que la pastilla refleje el destino nuevo sin
  /// esperar al proximo tick. Marca "Comprobando" al instante (la
  /// sonda puede tardar hasta dos veces el timeout) y es
  /// idempotente: una sonda en curso absorbe las llamadas extra.
  void refresh() {
    _update(LanStatus.checking);
    unawaited(_tick());
  }

  /// Solo notifica cuando el estado cambia: nada de reconstruir la
  /// interfaz en cada ciclo si nada se movio.
  void _update(LanStatus next) {
    if (_status == next) return;
    _status = next;
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Sondear solo con la app visible, igual que el inventario. Al
    // volver a primer plano se comprueba de inmediato: la red pudo
    // cambiar mientras la app estuve en segundo plano.
    if (state == AppLifecycleState.resumed) {
      if (_pollingWanted) {
        _startTimer();
        unawaited(_tick());
      }
    } else {
      _stopTimer();
    }
  }

  @override
  void dispose() {
    _pollingWanted = false;
    _stopTimer();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
