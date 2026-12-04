// Modal de rutas de conexion al servidor Cauce (pares Nombre -> URL):
// la pastilla LanBadge lo abre; la siembra trae 'Local sala' +
// 'Tailscale'; el header lleva una X de cierre (arriba a la izquierda)
// con el titulo debajo, y la pastilla de estado EN VIVO vive al pie,
// centrada encima del boton de alta; editar/eliminar viven en el menu
// desplegable de cada fila; eliminar exige PIN verificado contra el
// backend (login real, token descartado). Sin provider de
// ServerDirectory la pastilla queda informativa. Nunca pumpAndSettle:
// el punto del badge late en un loop infinito; los pumps son con
// duraciones explicitas.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import 'package:cauce_stream/core/config/api_config.dart';
import 'package:cauce_stream/core/network/api_client.dart';
import 'package:cauce_stream/services/auth_service.dart';
import 'package:cauce_stream/services/user_service.dart';
import 'package:cauce_stream/session/server_directory.dart';
import 'package:cauce_stream/session/session_controller.dart';
import 'package:cauce_stream/session/token_storage.dart';
import 'package:cauce_stream/widgets/identity_widgets.dart';

class _MemStorage implements ServerDirectoryStorage {
  final Map<String, String> data = {};

  @override
  Future<String?> read(String key) async => data[key];

  @override
  Future<void> write(String key, String value) async {
    data[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    data.remove(key);
  }
}

class _FakeTokenStorage implements TokenStorage {
  String? _token;
  String? _email;

  @override
  Future<void> clear() async {
    _token = null;
    _email = null;
  }

  @override
  Future<String?> readRememberedEmail() async => _email;

  @override
  Future<String?> readToken() async => _token;

  @override
  Future<void> saveSession({
    required String token,
    String? rememberedEmail,
  }) async {
    _token = token;
    if (rememberedEmail != null && rememberedEmail.isNotEmpty) {
      _email = rememberedEmail;
    }
  }
}

/// Directorio recien sembrado: 'Local sala' (activa) + 'Tailscale'.
Future<ServerDirectory> _directory() async {
  final directory = ServerDirectory(storage: _MemStorage());
  await directory.load();
  return directory;
}

/// Sesion con un backend simulado: el login responde [status] con el
/// cuerpo dado (200 valido / 401 credenciales malas).
SessionController _session(http.Client client) {
  final apiClient = ApiClient(client: client, baseUrl: 'http://test:8000/api');
  return SessionController(
    storage: _FakeTokenStorage(),
    authService: AuthService(client: apiClient),
    userService: UserService(client: apiClient),
    apiClient: apiClient,
  );
}

Widget _host(ServerDirectory directory, {SessionController? session}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<ServerDirectory>.value(value: directory),
      if (session != null) ChangeNotifierProvider.value(value: session),
    ],
    child: const MaterialApp(home: Scaffold(body: Center(child: LanBadge()))),
  );
}

/// Abre el modal desde la pastilla y deja pasar su transicion.
Future<void> _openSheet(WidgetTester tester, Widget host) async {
  await tester.pumpWidget(host);
  await tester.tap(find.byType(LanBadge));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

/// Abre el menu desplegable de la fila [row] (0 = primera lista) y
/// elige la opcion dada.
Future<void> _chooseMenuOption(
  WidgetTester tester,
  int row,
  String option,
) async {
  await tester.tap(find.byType(PopupMenuButton<String>).at(row));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
  await tester.tap(find.text(option).last);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
}

/// Deja correr (y terminar) el snackbar para no dejar timers
/// pendientes al cerrar el test.
Future<void> _drainSnackbar(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  setUp(() {
    ApiConfig.setRuntimeServerUrl(null);
  });

  tearDown(() {
    ApiConfig.setRuntimeServerUrl(null);
  });

  testWidgets('la pastilla abre el modal con las dos rutas sembradas'
      ' y pastilla de estado al pie', (tester) async {
    final directory = await _directory();

    await _openSheet(tester, _host(directory));

    expect(find.text('RUTAS DE CONEXION'), findsOneWidget);
    expect(find.byTooltip('Cerrar'), findsOneWidget);
    // Pastilla en vivo del header (sin ConnectivityController en el
    // harness: estado neutro, pero presente). El badge detras del
    // modal tambien muestra 'Comprobando': se busca el widget
    // header por tipo.
    expect(find.byType(ServerStatusPill), findsOneWidget);
    expect(find.text('Comprobando'), findsWidgets);
    expect(find.text('Local sala'), findsOneWidget);
    expect(find.text(ApiConfig.serverLocalUrl), findsOneWidget);
    expect(find.text('Tailscale'), findsOneWidget);
    expect(find.text(ApiConfig.serverTailscaleUrl), findsOneWidget);
  });

  testWidgets('la X de la esquina cierra el modal', (tester) async {
    final directory = await _directory();

    await _openSheet(tester, _host(directory));
    expect(find.text('RUTAS DE CONEXION'), findsOneWidget);

    await tester.tap(find.byTooltip('Cerrar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('RUTAS DE CONEXION'), findsNothing);
  });

  testWidgets('alta de un servidor desde el modal: normaliza y persiste',
      (tester) async {
    final directory = await _directory();

    await _openSheet(tester, _host(directory));
    await tester.tap(find.text('Añadir ruta'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Respaldo');
    await tester.enterText(fields.at(1), '10.0.0.9:8000/');
    await tester.tap(find.text('Guardar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // De vuelta en la lista, con la URL ya normalizada.
    expect(find.text('RUTAS DE CONEXION'), findsOneWidget);
    expect(find.text('Respaldo'), findsOneWidget);
    expect(find.text('http://10.0.0.9:8000'), findsOneWidget);
    expect(
      find.text('Ruta Respaldo agregada.'),
      findsOneWidget,
    );
    expect(directory.endpoints, hasLength(3));
    await _drainSnackbar(tester);
  });

  testWidgets('alta con direccion invalida muestra error en el formulario',
      (tester) async {
    final directory = await _directory();

    await _openSheet(tester, _host(directory));
    await tester.tap(find.text('Añadir ruta'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Casa');
    await tester.enterText(fields.at(1), 'dirección que no es url');
    await tester.tap(find.text('Guardar'));
    await tester.pump();

    expect(
      find.text('La direccion no es valida (p. ej. 10.15.1.150:8000).'),
      findsOneWidget,
    );
    expect(directory.endpoints, hasLength(2));
  });

  testWidgets('tocar Tailscale lo activa con feedback y persiste',
      (tester) async {
    final directory = await _directory();

    await _openSheet(tester, _host(directory));
    await tester.tap(find.text('Tailscale'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(directory.active!.name, 'Tailscale');
    expect(ApiConfig.activeServerUrl, ApiConfig.serverTailscaleUrl);
    await _drainSnackbar(tester);
  });

  testWidgets('el menu desplegable abre la edicion del par',
      (tester) async {
    final directory = await _directory();

    await _openSheet(tester, _host(directory));
    await _chooseMenuOption(tester, 0, 'Editar');

    expect(find.text('EDITAR RUTA'), findsOneWidget);
    expect(find.text('Local sala'), findsOneWidget);
  });

  testWidgets('no se puede eliminar el servidor activo', (tester) async {
    final directory = await _directory();

    await _openSheet(tester, _host(directory));
    // La primera fila es 'Local sala', la activa.
    await _chooseMenuOption(tester, 0, 'Eliminar');
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      find.text('Activa otra ruta antes de eliminar esta.'),
      findsOneWidget,
    );
    expect(directory.endpoints, hasLength(2));
    await _drainSnackbar(tester);
  });

  testWidgets('eliminar un par exige PIN correcto', (tester) async {
    final directory = await _directory();
    final session = _session(
      MockClient(
        (request) async => http.Response(
          '{"access_token": "a.b.c", "token_type": "bearer"}',
          200,
        ),
      ),
    );

    await _openSheet(tester, _host(directory, session: session));
    // Segunda fila: 'Tailscale' (inactiva, eliminable).
    await _chooseMenuOption(tester, 1, 'Eliminar');

    // Dialogo de confirmacion con PIN.
    expect(find.text('ELIMINAR RUTA'), findsOneWidget);
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'mediador@ucaldas.edu.co');
    await tester.enterText(fields.at(1), '0000');
    await tester.tap(find.widgetWithText(FilledButton, 'Eliminar'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('ELIMINAR RUTA'), findsNothing);
    expect(directory.endpoints, hasLength(1));
    expect(directory.endpoints.single.name, 'Local sala');
    expect(
      find.text('Ruta Tailscale eliminada.'),
      findsOneWidget,
    );
    await _drainSnackbar(tester);
  });

  testWidgets('PIN incorrecto bloquea la eliminacion', (tester) async {
    final directory = await _directory();
    final session = _session(
      MockClient(
        (request) async => http.Response('{"detail": "Bad credentials"}', 401),
      ),
    );

    await _openSheet(tester, _host(directory, session: session));
    await _chooseMenuOption(tester, 1, 'Eliminar');

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'mediador@ucaldas.edu.co');
    await tester.enterText(fields.at(1), '1111');
    await tester.tap(find.widgetWithText(FilledButton, 'Eliminar'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    // El dialogo sigue abierto con el error y el par sigue en pie.
    expect(find.text('ELIMINAR RUTA'), findsOneWidget);
    expect(find.text('Correo o PIN incorrectos.'), findsOneWidget);
    expect(directory.endpoints, hasLength(2));

    await tester.tap(find.text('Cancelar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('ELIMINAR RUTA'), findsNothing);
    expect(directory.endpoints, hasLength(2));
  });

  testWidgets('sin sesion disponible no se elimina (verificacion de PIN no '
      'posible)', (tester) async {
    final directory = await _directory();

    await _openSheet(tester, _host(directory)); // sin SessionController
    await _chooseMenuOption(tester, 1, 'Eliminar');
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      find.text('No se pudo verificar el PIN: sesion no disponible.'),
      findsOneWidget,
    );
    expect(directory.endpoints, hasLength(2));
    await _drainSnackbar(tester);
  });

  testWidgets('sin provider de directorio la pastilla no abre nada',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: Center(child: LanBadge()))),
    );
    await tester.pump();

    await tester.tap(find.byType(LanBadge));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('RUTAS DE CONEXION'), findsNothing);
  });
}
