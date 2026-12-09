/// Tests del coordinador de las Alertas de Desconexion: ajuste
/// persistente, permiso y ciclo de vida del servicio en primer
/// plano (canal del plugin simulado).
library;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cauce_stream/controllers/disconnect_alerts_controller.dart';
import 'package:cauce_stream/core/disconnect/disconnect_notifier.dart';
import 'package:cauce_stream/core/settings/disconnect_alerts_settings.dart';

/// Notificador falso: sin canales de notificacion reales; el
/// resultado del permiso se configura por test.
class _FakeNotifier extends DisconnectNotifier {
  _FakeNotifier({this.grantPermission = true});

  final bool grantPermission;

  @override
  bool get supported => true;

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> requestPermission() async => grantPermission;

  @override
  Future<void> notifyDisconnected({
    required int deviceId,
    required String deviceName,
  }) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methodsChannel = MethodChannel('flutter_foreground_task/methods');
  final calls = <String>[];
  var runningService = false;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    calls.clear();
    runningService = false;
    TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methodsChannel, (call) async {
          calls.add(call.method);
          // Estado realista: arrancar/parar mueve la bandera, y el
          // startService del plugin la re-verifica por dentro.
          if (call.method == 'startService') runningService = true;
          if (call.method == 'stopService') runningService = false;
          if (call.method == 'isRunningService') return runningService;
          return null;
        });
  });

  tearDown(() {
    TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methodsChannel, null);
  });

  DisconnectAlertsController build({bool grantPermission = true}) {
    return DisconnectAlertsController(
      settings: DisconnectAlertsSettings(),
      notifier: _FakeNotifier(grantPermission: grantPermission),
    );
  }

  test('instalacion nueva: desactivado por defecto', () async {
    final controller = build();
    await controller.bootstrap();
    expect(controller.enabled, isFalse);
    // Ni siquiera intenta arrancar el servicio.
    expect(calls, isEmpty);
  });

  test('activar pide permiso, persiste y arranca el servicio',
      () async {
    final controller = build();
    await controller.bootstrap();

    final ok = await controller.enable();

    expect(ok, isTrue);
    expect(controller.enabled, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('alerts.disconnect_enabled'), isTrue);
    expect(calls, contains('startService'));
  });

  test('permiso denegado: nada cambia y no arranca el servicio',
      () async {
    final controller = build(grantPermission: false);
    await controller.bootstrap();

    final ok = await controller.enable();

    expect(ok, isFalse);
    expect(controller.enabled, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('alerts.disconnect_enabled'), isNull);
    expect(calls, isNot(contains('startService')));
  });

  test('desactivar persiste y detiene el servicio en marcha',
      () async {
    final controller = build();
    await controller.bootstrap();
    await controller.enable();
    // El servicio quedo corriendo.
    runningService = true;

    await controller.disable();

    expect(controller.enabled, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('alerts.disconnect_enabled'), isFalse);
    expect(calls, contains('stopService'));
  });

  test('syncWithSession reinicia el servicio activo (token nuevo)',
      () async {
    final controller = build();
    await controller.bootstrap();
    await controller.enable();
    runningService = true;

    await controller.syncWithSession();

    // Reinicio = stop + start con el token vigente (el plugin
    // verifica el estado despues de cada operacion, asi que se
    // comprueba el orden, no la ultima llamada).
    expect(calls, contains('stopService'));
    final lastStop = calls.lastIndexOf('stopService');
    final lastStart = calls.lastIndexOf('startService');
    expect(lastStart, greaterThan(lastStop));
  });

  test('sessionEnded detiene el servicio (logout)', () async {
    final controller = build();
    await controller.bootstrap();
    await controller.enable();
    runningService = true;

    await controller.sessionEnded();

    expect(calls, contains('stopService'));
  });
}
