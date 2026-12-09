/// Coordinador de las Alertas de Desconexion: ajuste persistente,
/// permiso de notificaciones y ciclo de vida del servicio en
/// primer plano de Android.
///
/// El servicio es el UNICO detector de desconexiones (sondea y
/// notifica, con la app en primer o segundo plano); el sondeo de
/// UI del DevicesController no notifica nada. Las alertas exigen
/// sesion: el inventario pide token, asi que el servicio se
/// arranca al montar el shell (sesion valida) y se detiene al
/// desmontarlo (logout). En plataformas sin servicio (Windows,
/// web) todo es no-op y el perfil no muestra la seccion.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import '../core/disconnect/disconnect_notifier.dart';
import '../core/disconnect/disconnect_task.dart';
import '../core/settings/disconnect_alerts_settings.dart';

class DisconnectAlertsController extends ChangeNotifier {
  DisconnectAlertsController({
    required DisconnectAlertsSettings settings,
    required DisconnectNotifier notifier,
  }) : _settings = settings,
       _notifier = notifier;

  final DisconnectAlertsSettings _settings;
  final DisconnectNotifier _notifier;

  bool _enabled = false;
  bool get enabled => _enabled;

  bool _busy = false;
  bool get busy => _busy;

  /// Arranque de la app: canal del servicio, motor de
  /// notificaciones y ajuste guardado (false en instalacion
  /// nueva). Idempotente.
  Future<void> bootstrap() async {
    await _notifier.initialize();
    if (_notifier.supported) {
      // Notificacion del servicio: importancia baja y silenciosa
      // (es el aviso permanente que Android exige, no una alerta);
      // las desconexiones usan el canal alto del notificador.
      FlutterForegroundTask.init(
        androidNotificationOptions: AndroidNotificationOptions(
          channelId: 'cauce_disconnect_service',
          channelName: 'Alertas de Desconexion',
          channelDescription:
              'Servicio en segundo plano que avisa cuando un '
              'dispositivo de la sala se desconecta',
          channelImportance: NotificationChannelImportance.LOW,
          priority: NotificationPriority.LOW,
        ),
        iosNotificationOptions: const IOSNotificationOptions(),
        foregroundTaskOptions: ForegroundTaskOptions(
          eventAction: ForegroundTaskEventAction.repeat(10000),
          allowWakeLock: true,
          allowWifiLock: true,
        ),
      );
    }
    _enabled = await _settings.isEnabled();
    notifyListeners();
  }

  /// Activa las alertas: pide el permiso de notificaciones,
  /// persiste el ajuste y arranca el servicio. Devuelve false si
  /// el usuario denego el permiso (nada cambia).
  Future<bool> enable() async {
    if (_busy || !_notifier.supported) return false;
    _busy = true;
    notifyListeners();
    try {
      final granted = await _notifier.requestPermission();
      if (!granted) return false;
      await _settings.setEnabled(true);
      _enabled = true;
      await _startService(restartIfRunning: true);
      return true;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// Desactiva las alertas: persiste el ajuste y detiene el
  /// servicio (la notificacion permanente desaparece).
  Future<void> disable() async {
    if (_busy || !_notifier.supported) return;
    _busy = true;
    notifyListeners();
    try {
      await _settings.setEnabled(false);
      _enabled = false;
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.stopService();
      }
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// Al montar el shell (sesion valida): mantiene el servicio en
  /// marcha si el ajuste sigue activo — reiniciandolo para
  /// capturar el token vigente — y lo detiene si no.
  Future<void> syncWithSession() async {
    if (!_notifier.supported) return;
    if (_enabled) {
      await _startService(restartIfRunning: true);
    } else if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.stopService();
    }
  }

  /// Al desmontar el shell (logout): sin sesion no hay nada que
  /// sondear (el inventario pide token).
  Future<void> sessionEnded() async {
    if (!_notifier.supported) return;
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.stopService();
    }
  }

  /// Al conmutar de servidor en runtime: el handler capturo la
  /// URL al arrancar, asi que el servicio debe reiniciarse para
  /// sondear el destino nuevo.
  Future<void> restartForServerChange() async {
    if (!_notifier.supported || !_enabled) return;
    if (await FlutterForegroundTask.isRunningService) {
      await _startService(restartIfRunning: true);
    }
  }

  Future<void> _startService({bool restartIfRunning = false}) async {
    final running = await FlutterForegroundTask.isRunningService;
    if (running && !restartIfRunning) return;
    if (running) await FlutterForegroundTask.stopService();
    await FlutterForegroundTask.startService(
      // specialUse: sin el tope de 6 h/24 h de dataSync en
      // Android 15+, clave para una sala que opera todo el dia.
      serviceTypes: [ForegroundServiceTypes.specialUse],
      notificationTitle: 'Cauce',
      notificationText: 'Alertas de desconexion activas',
      callback: disconnectTaskStartCallback,
    );
  }
}
