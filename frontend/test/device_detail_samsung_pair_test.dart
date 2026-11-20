/// Ubicacion de la tarjeta de vinculacion Samsung en el detalle:
///
/// - TV SIN vincular: la tarjeta vive junto a las ACCIONES, a la vista
///   (es lo unico pendiente para poder controlar la TV).
/// - TV YA vinculada: la tarjeta se muda al panel INFORMACION
///   desplegado, antes de la zona de eliminacion, fuera del camino de
///   las acciones cotidianas.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import 'package:cauce_stream/controllers/devices_controller.dart';
import 'package:cauce_stream/controllers/media_library_controller.dart';
import 'package:cauce_stream/core/network/api_client.dart';
import 'package:cauce_stream/models/device.dart';
import 'package:cauce_stream/screens/devices/device_detail_screen.dart';
import 'package:cauce_stream/services/assignment_service.dart';
import 'package:cauce_stream/services/auth_service.dart';
import 'package:cauce_stream/services/device_service.dart';
import 'package:cauce_stream/services/media_service.dart';
import 'package:cauce_stream/services/thumbnail_service.dart';
import 'package:cauce_stream/services/user_service.dart';
import 'package:cauce_stream/session/session_controller.dart';
import 'package:cauce_stream/session/token_storage.dart';

Map<String, dynamic> _samsung({String? pairName}) => {
      'id': 1,
      'device_uid': 'vitrina-maker',
      'name': 'Vitrina Maker',
      'type': 'samsung_tv',
      'status': 'online',
      'device_state': 'active',
      'ws_connected': false,
      'ip_address': '10.15.1.156',
      'mac_address': '04:CB:01:71:AB:A6',
      'power_pair_name': pairName,
      'created_at': '2026-11-20T10:00:00',
      'updated_at': '2026-11-20T10:00:00',
    };

Future<void> _pumpDetail(WidgetTester tester, Map<String, dynamic> deviceJson) {
  final client = MockClient((request) async {
    if (request.url.path == '/api/devices') {
      return http.Response(
        jsonEncode([deviceJson]),
        200,
        headers: {'content-type': 'application/json'},
      );
    }
    return http.Response(
      '[]',
      200,
      headers: {'content-type': 'application/json'},
    );
  });
  final api = ApiClient(baseUrl: 'http://server:8000/api', client: client);
  final mediaService = MediaService(client: api);
  final devices = DevicesController(
    service: DeviceService(client: api),
    assignmentService: AssignmentService(client: api),
  );
  final mediaLibrary = MediaLibraryController(
    service: mediaService,
    thumbnails: ThumbnailService(
      service: mediaService,
      cacheDirectory: Directory.systemTemp.createTempSync('cauce_samsung'),
    ),
  );
  return devices.refresh().then((_) {
    return tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SessionController>.value(
            value: _FakeSession(apiClient: api),
          ),
          ChangeNotifierProvider.value(value: devices),
          ChangeNotifierProvider.value(value: mediaLibrary),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: DeviceDetailScreen(device: Device.fromJson(deviceJson)),
          ),
        ),
      ),
    );
  });
}

void main() {
  testWidgets('TV sin vincular: la tarjeta vive junto a las acciones',
      (tester) async {
    await _pumpDetail(tester, _samsung());
    await tester.pump(const Duration(milliseconds: 300));

    // Pendiente de emparejamiento: visible sin desplegar nada.
    expect(find.text('TV sin vincular'), findsOneWidget);
    expect(find.text('Vincular TV'), findsOneWidget);

    // Y queda debajo de las acciones.
    final accionesY = tester.getTopLeft(find.text('ACCIONES')).dy;
    final tarjetaY = tester.getTopLeft(find.text('TV sin vincular')).dy;
    expect(
      tarjetaY,
      greaterThan(accionesY),
      reason: 'la tarjeta de vinculacion va debajo de las acciones',
    );
  });

  testWidgets('TV ya vinculada: la tarjeta se muda al panel de '
      'informacion, antes de la zona de eliminacion', (tester) async {
    await _pumpDetail(tester, _samsung(pairName: 'MAKER-SERVER'));
    await tester.pump(const Duration(milliseconds: 300));

    // Ya no ocupa el lugar de las acciones ni hay tarjeta visible.
    expect(find.text('Vinculada como "MAKER-SERVER"'), findsNothing);
    expect(find.text('Vincular de nuevo'), findsNothing);

    // Al desplegar INFORMACION aparece la tarjeta de vinculacion.
    await tester.ensureVisible(find.text('INFORMACION'));
    await tester.tap(find.text('INFORMACION'), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Vinculada como "MAKER-SERVER"'), findsOneWidget);
    expect(find.text('Vincular de nuevo'), findsOneWidget);

    // Y vive ANTES de la zona de eliminacion (danger zone).
    final tarjetaY = tester.getTopLeft(
      find.text('Vinculada como "MAKER-SERVER"'),
    ).dy;
    final dangerY = tester.getTopLeft(
      find.text('Eliminar Dispositivo del Inventario'),
    ).dy;
    expect(
      tarjetaY,
      lessThan(dangerY),
      reason: 'la vinculacion va antes de la seccion de eliminar',
    );
  });

  testWidgets('emparejar: dialogo bloqueante durante la espera y '
      'resultado al terminar (nunca a ciegas)', (tester) async {
    // Superficie tipo tablet: el detalle completo a la vista.
    tester.view.physicalSize = const Size(1024, 1366);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final client = MockClient((request) async {
      final path = request.url.path;
      if (path == '/api/devices') {
        return http.Response(
          jsonEncode([_samsung()]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path.endsWith('/samsung/pair')) {
        // Latencia simulada: da tiempo a que el dialogo bloqueante
        // se dibuje antes de que llegue la respuesta.
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return http.Response(
          jsonEncode({
            'device_uid': 'vitrina-maker',
            'paired': true,
            'status': 'paired',
            'pair_name': 'MAKER-SERVER',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response(
        '[]',
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final api = ApiClient(baseUrl: 'http://server:8000/api', client: client);
    final mediaService = MediaService(client: api);
    final devices = DevicesController(
      service: DeviceService(client: api),
      assignmentService: AssignmentService(client: api),
    );
    final mediaLibrary = MediaLibraryController(
      service: mediaService,
      thumbnails: ThumbnailService(
        service: mediaService,
        cacheDirectory: Directory.systemTemp.createTempSync('cauce_pair'),
      ),
    );
    await devices.refresh();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SessionController>.value(
            value: _FakeSession(apiClient: api),
          ),
          ChangeNotifierProvider.value(value: devices),
          ChangeNotifierProvider.value(value: mediaLibrary),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: DeviceDetailScreen(device: Device.fromJson(_samsung())),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    // Abre la hoja de confirmacion (tarjeta de la TV sin vincular).
    expect(find.text('Vincular TV'), findsOneWidget);
    await tester.ensureVisible(find.text('Vincular TV'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('Vincular TV'));
    // Sin pumpAndSettle: el conector del canal Samsung anima en bucle
    // (por diseño) y nunca "asienta".
    await tester.pump(const Duration(milliseconds: 400));

    // En el dialogo de confirmacion el boton es el segundo
    // 'Vincular TV' (la tarjeta sigue visible detras).
    expect(find.text('Vincular TV'), findsNWidgets(2));
    await tester.tap(find.text('Vincular TV').last);
    // pump() sin avanzar el reloj: el dialogo de espera aparece y el
    // mock (que responde a los 50 ms) todavia no ha contestado.
    await tester.pump();

    // La espera nunca es invisible: dialogo bloqueante en pantalla.
    expect(find.text('SOLICITANDO PERMISO A LA TV'), findsOneWidget);

    // Al responder el servidor, el dialogo se cierra solo y llega el
    // resultado al snackbar.
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('SOLICITANDO PERMISO A LA TV'), findsNothing);
    expect(
      find.text(
        'TV vinculada: token guardado. Ya puedes encenderla y apagarla.',
      ),
      findsOneWidget,
    );
  });
}

class _FakeSession extends SessionController {
  _FakeSession({required ApiClient apiClient})
    : super(
        storage: _FakeStorage(),
        authService: AuthService(client: apiClient),
        userService: UserService(client: apiClient),
        apiClient: apiClient,
      );

  @override
  bool get isAdmin => true;
}

class _FakeStorage implements TokenStorage {
  @override
  Future<void> clear() async {}

  @override
  Future<String?> readRememberedEmail() async => null;

  @override
  Future<String?> readToken() async => null;

  @override
  Future<void> saveSession({
    required String token,
    String? rememberedEmail,
  }) async {}
}
