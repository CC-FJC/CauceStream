/// Dialogo de edicion de dispositivo (_EditDeviceDialog): el selector
/// de tipo debe caber en pantallas angostas sin overflow (los rótulos
/// largos como "Google TV / Android TV" y los tipos legacy) tanto en
/// el boton cerrado como en el menu desplegado.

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

Map<String, dynamic> _device() => {
  'id': 1,
  'device_uid': 'tv-sala-norte',
  'name': 'TV Sala Norte',
  'type': 'samsung_tizen',
  'status': 'online',
  'device_state': 'active',
  'ws_connected': true,
  'ip_address': '10.15.1.10',
  'created_at': '2026-10-20T10:00:00',
  'updated_at': '2026-10-27T10:00:00',
};

void main() {
  testWidgets('el selector de tipo no desborda en pantallas angostas '
      '(boton cerrado y menu desplegado)', (tester) async {
    // Ancho que reproduce el dialogo angosto del telefono real sin
    // tocar limites ajenos (con la fuente Ahem de los tests el badge
    // LAN del encabezado mide mas que con la fuente real).
    tester.view.physicalSize = const Size(480, 680);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final client = MockClient((request) async => http.Response(
        '[]', 200, headers: {'content-type': 'application/json'}));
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
        cacheDirectory: Directory.systemTemp.createTempSync('cauce_editdlg'),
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
            body: DeviceDetailScreen(device: Device.fromJson(_device())),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Abrir el dialogo de edicion (el tipo legacy 'samsung_tizen' va
    // como item extra "(legacy)").
    await tester.ensureVisible(find.byTooltip('Editar dispositivo'));
    await tester.pump();
    await tester.tap(find.byTooltip('Editar dispositivo'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Editar dispositivo'), findsOneWidget);

    // Desplegar el menu: los rotulos largos deben caber (o recortarse)
    // sin excepcion de RenderFlex.
    await tester.tap(find.text('samsung_tizen (legacy)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Google TV / Android TV'), findsOneWidget);
    expect(find.text('TV Samsung (Tizen)'), findsOneWidget);
  });

  testWidgets('guardar envia nombre, tipo, IP y MAC (PATCH)',
      (tester) async {
    Map<String, dynamic>? patchBody;
    var patchCalls = 0;
    final client = MockClient((request) async {
      final path = request.url.path;
      if (path == '/api/devices/tv-sala-norte' &&
          request.method == 'PATCH') {
        patchCalls++;
        patchBody = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode(_device()
            ..['name'] = 'TV Sala Norte 2'
            ..['ip_address'] = '10.15.1.99'),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response(
        '[]', 200, headers: {'content-type': 'application/json'});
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
        cacheDirectory: Directory.systemTemp.createTempSync('cauce_editdlg2'),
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
            body: DeviceDetailScreen(device: Device.fromJson(_device())),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.ensureVisible(find.byTooltip('Editar dispositivo'));
    await tester.pump();
    await tester.tap(find.byTooltip('Editar dispositivo'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Nombre e IP editables ademas de tipo y MAC.
    expect(find.widgetWithText(TextField, 'Nombre'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'IP (vacia = sin cambio)'),
        findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Nombre'),
      'TV Sala Norte 2',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'IP (vacia = sin cambio)'),
      '10.15.1.99',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'MAC (Wake-on-LAN, opcional)'),
      '7C:01:3E:7A:7D:52',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Guardar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(patchCalls, 1);
    expect(patchBody!['name'], 'TV Sala Norte 2');
    expect(patchBody!['ip_address'], '10.15.1.99');
    expect(patchBody!['type'], 'samsung_tizen');
    expect(patchBody!['mac_address'], '7C:01:3E:7A:7D:52');
    // El dialogo cerro con exito.
    expect(find.text('Editar dispositivo'), findsNothing);
  });

  testWidgets('la IP invalida no sale del dialogo', (tester) async {
    final client = MockClient((request) async => http.Response(
        '[]', 200, headers: {'content-type': 'application/json'}));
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
        cacheDirectory: Directory.systemTemp.createTempSync('cauce_editdlg3'),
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
            body: DeviceDetailScreen(device: Device.fromJson(_device())),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.ensureVisible(find.byTooltip('Editar dispositivo'));
    await tester.pump();
    await tester.tap(find.byTooltip('Editar dispositivo'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.enterText(
      find.widgetWithText(TextField, 'IP (vacia = sin cambio)'),
      'no-es-una-ip',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Guardar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Sin PATCH: el error queda visible dentro del dialogo.
    expect(find.text('Introduce una direccion IP valida.'), findsOneWidget);
    expect(find.text('Editar dispositivo'), findsOneWidget);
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
