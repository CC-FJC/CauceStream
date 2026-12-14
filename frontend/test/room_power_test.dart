// Pruebas del Control Maestro de Sala (ver backend/docs/room_master.md):
// parseo de modelos, RoomService con http.Client falso (202 / 400 / 409 /
// 403 / red), logica del RoomController (sondeo del job hasta terminar)
// y Control Maestro en la pestana Dispositivos (confirmacion con PIN).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fake_async/fake_async.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import 'package:cauce_stream/controllers/devices_controller.dart';
import 'package:cauce_stream/controllers/media_library_controller.dart';
import 'package:cauce_stream/controllers/room_controller.dart';
import 'package:cauce_stream/controllers/schedule_controller.dart';
import 'package:cauce_stream/core/network/api_client.dart';
import 'package:cauce_stream/core/network/api_exception.dart';
import 'package:cauce_stream/models/room_power.dart';
import 'package:cauce_stream/screens/devices/devices_screen.dart';
import 'package:cauce_stream/services/assignment_service.dart';
import 'package:cauce_stream/services/auth_service.dart';
import 'package:cauce_stream/services/device_service.dart';
import 'package:cauce_stream/services/media_service.dart';
import 'package:cauce_stream/services/room_service.dart';
import 'package:cauce_stream/services/thumbnail_service.dart';
import 'package:cauce_stream/services/user_service.dart';
import 'package:cauce_stream/session/session_controller.dart';
import 'package:cauce_stream/session/token_storage.dart';

Map<String, dynamic> resultJson({
  String uid = 'UID-0',
  String name = 'Pantalla 0',
  String method = 'fake',
  bool success = true,
}) => {
  'device_uid': uid,
  'name': name,
  'method': method,
  'executed': success,
  'success': success,
  'detail': success ? 'ok' : 'fallo simulado',
};

Map<String, dynamic> jobJson({
  String state = 'completed',
  String action = 'on',
  int total = 3,
  int succeeded = 3,
  List<Map<String, dynamic>>? results,
}) => {
  'state': state,
  'action': action,
  'job_id': 'abc12345',
  'total': total,
  'succeeded': succeeded,
  'failed': total - succeeded,
  'results': results ??
      [
        for (var i = 0; i < total; i++)
          resultJson(uid: 'UID-$i', name: 'Pantalla $i'),
      ],
  'started_at': '2026-10-26T08:30:00',
  'finished_at': '2026-10-26T08:31:00',
};

void main() {
  group('RoomPowerAction', () {
    test('parsea on/off y rechaza cualquier otra cosa', () {
      expect(RoomPowerAction.parse('on'), RoomPowerAction.on);
      expect(RoomPowerAction.parse('off'), RoomPowerAction.off);
      expect(RoomPowerAction.on.wireName, 'on');
      expect(
        () => RoomPowerAction.parse('reboot'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('RoomPowerAccepted / RoomPowerStatus (fromJson)', () {
    test('mapea el 202 del POST: job aceptado con inventario', () {
      final accepted = RoomPowerAccepted.fromJson({
        'action': 'on',
        'job_id': 'abc12345',
        'total': 3,
      });
      expect(accepted.action, RoomPowerAction.on);
      expect(accepted.jobId, 'abc12345');
      expect(accepted.total, 3);
    });

    test('valida la accion de la respuesta', () {
      expect(
        () => RoomPowerAccepted.fromJson({
          'action': 'restart',
          'job_id': 'x',
          'total': 1,
        }),
        throwsA(isA<FormatException>()),
      );
    });

    test('mapea el GET: job en curso con resultados parciales', () {
      final status = RoomPowerStatus.fromJson(jobJson(
        state: 'running',
        succeeded: 1,
        results: [resultJson()],
      ));
      expect(status.isRunning, isTrue);
      expect(status.total, 3);
      expect(status.succeeded, 1);
      expect(status.failed, 2);
      expect(status.results, hasLength(1));
      expect(status.results.single.deviceUid, 'UID-0');
      expect(status.results.single.method, 'fake');
    });

    test('mapea el GET: nunca ha corrido (tras reiniciar el backend)', () {
      final status = RoomPowerStatus.fromJson({'state': 'none'});
      expect(status.isRunning, isFalse);
      expect(status.isCompleted, isFalse);
      expect(status.results, isEmpty);
    });

    test('resumen del job terminado: limpio y con fallos', () {
      expect(
        RoomPowerStatus.fromJson(jobJson()).summaryLabel,
        'Completado: 3 de 3 dispositivos',
      );
      expect(
        RoomPowerStatus.fromJson(
          jobJson(
            succeeded: 2,
            results: [
              resultJson(uid: 'UID-0', name: 'Pantalla 0'),
              resultJson(uid: 'UID-1', name: 'Pantalla 1'),
              resultJson(uid: 'UID-2', name: 'TV Sala', success: false),
            ],
          ),
        ).summaryLabel,
        '2 de 3 ok; fallo: TV Sala',
      );
    });
  });

  group('RoomService', () {
    test('setPower envia el contrato del POST /room/power (accion + PIN)',
        () async {
      http.Request? captured;
      final client = MockClient((request) async {
        captured = request;
        return http.Response(
          jsonEncode({'action': 'on', 'job_id': 'abc12345', 'total': 2}),
          202,
          headers: {'content-type': 'application/json'},
        );
      });
      final service = _service(client);

      final accepted =
          await service.setPower(RoomPowerAction.on, pin: '1234');

      expect(accepted.total, 2);
      expect(captured!.method, 'POST');
      expect(captured!.url.path, '/api/room/power');
      expect(jsonDecode(captured!.body), {'action': 'on', 'pin': '1234'});
    });

    test('getStatus mapea el 200 con el progreso del job', () async {
      Uri? requested;
      final client = MockClient((request) async {
        requested = request.url;
        return http.Response(
          jsonEncode(jobJson(state: 'running', succeeded: 1)),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final service = _service(client);

      final status = await service.getStatus();

      expect(requested!.path, '/api/room/power');
      expect(status.isRunning, isTrue);
      expect(status.succeeded, 1);
    });

    test('un 400 de PIN incorrecto se expone como ApiException', () async {
      final client = MockClient(
        (request) async => http.Response(
          jsonEncode({
            'code': 'bad_request',
            'detail': 'Wrong PIN',
          }),
          400,
          headers: {'content-type': 'application/json'},
        ),
      );
      final service = _service(client);

      await expectLater(
        service.setPower(RoomPowerAction.off, pin: '9999'),
        throwsA(
          isA<ApiException>().having((e) => e.statusCode, 'statusCode', 400),
        ),
      );
    });

    test('un 409 de orden en curso se expone como ApiException', () async {
      final client = MockClient(
        (request) async => http.Response(
          jsonEncode({
            'code': 'conflict',
            'detail': 'A master power job is already running',
          }),
          409,
          headers: {'content-type': 'application/json'},
        ),
      );
      final service = _service(client);

      await expectLater(
        service.setPower(RoomPowerAction.on, pin: '1234'),
        throwsA(
          isA<ApiException>().having((e) => e.statusCode, 'statusCode', 409),
        ),
      );
    });

    test('un 403 sin devices.control se expone como error de auth', () async {
      final client = MockClient(
        (request) async => http.Response(
          jsonEncode({
            'code': 'missing_permission',
            'detail': 'Sin permiso devices.control.',
          }),
          403,
          headers: {'content-type': 'application/json'},
        ),
      );
      final service = _service(client);

      final exception = await _capture(
        () => service.setPower(RoomPowerAction.on, pin: '1234'),
      );

      expect(exception, isA<ApiException>());
      final api = exception as ApiException;
      expect(api.isAuthError, isTrue);
      expect(api.statusCode, 403);
    });

    test('sin conexion con el servidor se clasifica como red', () async {
      final client = MockClient((request) async {
        throw http.ClientException('servidor caido');
      });
      final service = _service(client);

      final exception = await _capture(
        () => service.setPower(RoomPowerAction.on, pin: '1234'),
      );

      expect(exception, isA<ApiException>());
      expect((exception as ApiException).kind, ApiErrorKind.network);
    });
  });

  group('RoomController', () {
    test('202: fase running mientras el job corre, mensaje de orden '
        'enviada y progreso refrescado con el GET', () async {
      var getStatusCalls = 0;
      final client = MockClient((request) async {
        if (request.method == 'POST') {
          return http.Response(
            jsonEncode({'action': 'on', 'job_id': 'abc12345', 'total': 3}),
            202,
            headers: {'content-type': 'application/json'},
          );
        }
        getStatusCalls++;
        return http.Response(
          jsonEncode(jobJson(state: 'running', succeeded: 0, results: [])),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final controller = _controller(client);

      await controller.setPower(RoomPowerAction.on, pin: '1234');

      expect(controller.lastAction, RoomPowerAction.on);
      // El 202 nunca se presenta como "sala encendida".
      expect(controller.message, contains('Orden enviada'));
      expect(controller.message, contains('3 dispositivos'));
      expect(getStatusCalls, 1);
      // El GET manda: mientras el job corre la fase es running.
      expect(controller.phase, RoomPowerPhase.running);
      expect(controller.isBusy, isTrue);
      expect(controller.status?.isRunning, isTrue);

      controller.dispose();
    });

    test('400 de PIN: fase error con mensaje de reintento', () async {
      final client = MockClient(
        (request) async => http.Response(
          jsonEncode({'code': 'bad_request', 'detail': 'Wrong PIN'}),
          400,
          headers: {'content-type': 'application/json'},
        ),
      );
      final controller = _controller(client);

      await controller.setPower(RoomPowerAction.off, pin: '0000');

      expect(controller.phase, RoomPowerPhase.error);
      expect(controller.message, contains('PIN no coincide'));
    });

    test('409 de orden en curso: fase error con mensaje claro', () async {
      final client = MockClient(
        (request) async => http.Response(
          jsonEncode({
            'code': 'conflict',
            'detail': 'A master power job is already running',
          }),
          409,
          headers: {'content-type': 'application/json'},
        ),
      );
      final controller = _controller(client);

      await controller.setPower(RoomPowerAction.on, pin: '1234');

      expect(controller.phase, RoomPowerPhase.error);
      expect(controller.message, contains('Ya hay una orden'));
    });

    test('403: mensaje de permisos, sin lanzar', () async {
      final client = MockClient(
        (request) async => http.Response(
          jsonEncode({'code': 'missing_permission', 'detail': '403'}),
          403,
          headers: {'content-type': 'application/json'},
        ),
      );
      final controller = _controller(client);

      await controller.setPower(RoomPowerAction.on, pin: '1234');

      expect(controller.phase, RoomPowerPhase.error);
      expect(controller.message, 'No tienes permiso para controlar la sala.');
    });

    test('refreshStatus conserva el ultimo estado conocido en fallo',
        () async {
      var failStatus = false;
      final client = MockClient((request) async {
        if (failStatus) throw http.ClientException('servidor caido');
        return http.Response(
          jsonEncode(jobJson()),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final controller = _controller(client);

      await controller.refreshStatus();
      final before = controller.status;
      expect(before, isNotNull);

      failStatus = true;
      await controller.refreshStatus();
      expect(controller.status, same(before));

      controller.dispose();
    });

    test(
      'un envio en curso bloquea una segunda orden (sin doble POST)',
      () async {
        var posts = 0;
        var getStatusCalls = 0;
        final client = MockClient((request) async {
          if (request.method == 'POST') {
            posts++;
            return http.Response(
              jsonEncode({'action': 'on', 'job_id': 'j', 'total': 1}),
              202,
              headers: {'content-type': 'application/json'},
            );
          }
          getStatusCalls++;
          return http.Response(
            jsonEncode(jobJson(state: 'running', total: 1, results: [])),
            200,
            headers: {'content-type': 'application/json'},
          );
        });
        final controller = _controller(client);

        final first = controller.setPower(RoomPowerAction.on, pin: '1234');
        final second = controller.setPower(RoomPowerAction.on, pin: '1234');
        await Future.wait([first, second]);

        expect(posts, 1);
        expect(getStatusCalls, 1);

        controller.dispose();
      },
    );

    test('mientras el job corre, se sondea el GET hasta que termina', () {
      fakeAsync((async) {
        var getStatusCalls = 0;
        final client = MockClient((request) async {
          getStatusCalls++;
          final running = getStatusCalls == 1;
          return http.Response(
            jsonEncode(
              running
                  ? jobJson(state: 'running', succeeded: 0, results: [])
                  : jobJson(),
            ),
            200,
            headers: {'content-type': 'application/json'},
          );
        });
        final controller = _controller(client);

        // Primer GET: el job maestro esta corriendo.
        controller.refreshStatus();
        async.elapse(const Duration(milliseconds: 10));
        expect(getStatusCalls, 1);
        expect(controller.phase, RoomPowerPhase.running);

        // El sondeo refresca solo (5s) y ve el job terminado: fase
        // idle con el resumen (exitos y fallos con nombre).
        async.elapse(const Duration(seconds: 5));
        expect(getStatusCalls, 2);
        expect(controller.phase, RoomPowerPhase.idle);
        expect(controller.message, contains('Orden completada'));
        expect(controller.message, contains('3 de 3'));

        // Terminado el job, el sondeo se detiene.
        async.elapse(const Duration(seconds: 30));
        expect(getStatusCalls, 2);

        controller.dispose();
      });
    });

    test('job terminado con fallos: el resumen nombra los dispositivos',
        () {
      fakeAsync((async) {
        var getStatusCalls = 0;
        final client = MockClient((request) async {
          getStatusCalls++;
          return http.Response(
            jsonEncode(
              getStatusCalls == 1
                  ? jobJson(state: 'running', succeeded: 0, results: [])
                  : jobJson(
                      succeeded: 2,
                      results: [
                        resultJson(uid: 'UID-0', name: 'Pantalla 0'),
                        resultJson(uid: 'UID-1', name: 'Pantalla 1'),
                        resultJson(
                          uid: 'UID-2',
                          name: 'TV Sala',
                          success: false,
                        ),
                      ],
                    ),
            ),
            200,
            headers: {'content-type': 'application/json'},
          );
        });
        final controller = _controller(client);

        controller.refreshStatus();
        async.elapse(const Duration(milliseconds: 10));
        async.elapse(const Duration(seconds: 5));

        expect(controller.phase, RoomPowerPhase.idle);
        expect(controller.message, contains('fallos'));
        expect(controller.message, contains('TV Sala'));

        controller.dispose();
      });
    });
  });

  group('Control Maestro (DevicesScreen)', () {
    testWidgets('con devices.control se muestra; el flujo pide PIN, '
        'envia el POST y refleja el progreso del GET', (tester) async {
      final requests = <http.Request>[];
      var orderSent = false;
      final client = MockClient((request) async {
        requests.add(request);
        if (request.method == 'POST' && request.url.path == '/api/room/power') {
          orderSent = true;
          return http.Response(
            jsonEncode({'action': 'on', 'job_id': 'abc12345', 'total': 3}),
            202,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/room/power') {
          return http.Response(
            jsonEncode(
              orderSent
                  ? jobJson(state: 'running', succeeded: 0, results: [])
                  : {'state': 'none'},
            ),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/room/schedule') {
          return http.Response('null', 200);
        }
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final harness = await _pumpDevicesScreen(
        tester,
        client,
        session: _AdminSession(apiClient: _apiClient(client)),
      );

      // El Control Maestro nace cerrado: las acciones solo aparecen
      // al expandir la tarjeta (AnimatedCrossFade conserva el hijo
      // oculto en el arbol, por eso se comprueba lo golpeable).
      expect(find.text('Encender Sala').hitTestable(), findsNothing);
      await tester.tap(find.text('Control Maestro de Sala'));
      // Sin pumpAndSettle (el punto pulsante de estado repite para
      // siempre, igual que en shell_test) y con varios frames: el
      // AnimatedSize del desplegable avanza frame a frame.
      await _pumpFrames(tester);

      expect(find.text('Encender Sala').hitTestable(), findsOneWidget);
      expect(find.text('Apagar Sala').hitTestable(), findsOneWidget);

      // Confirmacion: es la sala completa y pide el PIN del operador.
      await tester.tap(find.text('Encender Sala'));
      await _pumpFrames(tester);
      expect(find.text('ENCENDER SALA'), findsOneWidget);
      expect(find.text('Tu PIN de autorizacion'), findsOneWidget);

      // Sin PIN completo el boton no dispara nada.
      await tester.enterText(
        find.widgetWithText(TextField, 'Tu PIN de autorizacion'),
        '12',
      );
      await tester.tap(find.text('Encender sala'));
      await _pumpFrames(tester);
      expect(
        requests.where(
          (r) => r.method == 'POST' && r.url.path == '/api/room/power',
        ),
        isEmpty,
      );
      expect(find.text('Introduce tu PIN de 4 digitos.'), findsOneWidget);

      // Con el PIN completo se envia el contrato y el sheet cierra.
      await tester.enterText(
        find.widgetWithText(TextField, 'Tu PIN de autorizacion'),
        '1234',
      );
      await tester.tap(find.text('Encender sala'));
      await tester.pump();
      await _pumpFrames(tester);

      // 202 = orden enviada (job en el servidor), nunca "sala
      // encendida".
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.textContaining('Orden enviada'), findsOneWidget);
      expect(find.textContaining('sala encendida'), findsNothing);

      final post = requests
          .where((r) => r.method == 'POST' && r.url.path == '/api/room/power')
          .single;
      expect(jsonDecode(post.body), {'action': 'on', 'pin': '1234'});
      expect(
        requests.any(
          (r) => r.method == 'GET' && r.url.path == '/api/room/power',
        ),
        isTrue,
      );

      // El job sigue corriendo al terminar el test: el sondeo del
      // controlador no debe dejar timers vivos.
      harness.room.dispose();
    });

    testWidgets('PIN rechazado por el servidor: el error queda dentro '
        'del sheet para reintentar', (tester) async {
      var pinAttempts = 0;
      final client = MockClient((request) async {
        if (request.method == 'POST' && request.url.path == '/api/room/power') {
          pinAttempts++;
          if (pinAttempts == 1) {
            return http.Response(
              jsonEncode({'code': 'bad_request', 'detail': 'Wrong PIN'}),
              400,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            jsonEncode({'action': 'off', 'job_id': 'j2', 'total': 0}),
            202,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/room/power') {
          return http.Response(
            jsonEncode(pinAttempts > 1 ? jobJson() : {'state': 'none'}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/room/schedule') {
          return http.Response('null', 200);
        }
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final harness = await _pumpDevicesScreen(
        tester,
        client,
        session: _AdminSession(apiClient: _apiClient(client)),
      );

      await tester.tap(find.text('Control Maestro de Sala'));
      await _pumpFrames(tester);
      await tester.tap(find.text('Apagar Sala'));
      await _pumpFrames(tester);

      await tester.enterText(
        find.widgetWithText(TextField, 'Tu PIN de autorizacion'),
        '9999',
      );
      await tester.tap(find.text('Apagar sala'));
      await tester.pump();
      await _pumpFrames(tester);

      // El sheet sigue abierto con el error visible para corregir.
      expect(find.text('APAGAR SALA'), findsOneWidget);
      expect(find.textContaining('PIN no coincide'), findsOneWidget);
      expect(pinAttempts, 1);

      // Corregir el PIN cierra el sheet con exito.
      await tester.enterText(
        find.widgetWithText(TextField, 'Tu PIN de autorizacion'),
        '1234',
      );
      await tester.tap(find.text('Apagar sala'));
      await tester.pump();
      await _pumpFrames(tester);
      expect(find.text('APAGAR SALA'), findsNothing);
      expect(pinAttempts, 2);

      harness.room.dispose();
    });

    testWidgets('sin devices.control la tarjeta maestra no se muestra', (
      tester,
    ) async {
      final client = MockClient(
        (request) async => http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        ),
      );
      // Sesion sin usuario cargado: equivalente a un mediador
      // (isAdmin false, sin `devices.control`).
      await _pumpDevicesScreen(
        tester,
        client,
        session: _MediatorSession(apiClient: _apiClient(client)),
      );

      expect(find.text('Control Maestro de Sala'), findsNothing);
      expect(find.text('Encender Sala'), findsNothing);
    });
  });
}

RoomService _service(http.Client client) {
  final apiClient = _apiClient(client);
  return RoomService(client: apiClient);
}

/// Avanza el reloj frame a frame: el desplegable del Control Maestro
/// (AnimatedCrossFade + AnimatedSize) y la hoja de confirmacion
/// progresan con cada frame, no con un unico salto temporal.
Future<void> _pumpFrames(WidgetTester tester, [int frames = 6]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

RoomController _controller(http.Client client) =>
    RoomController(service: _service(client));

ApiClient _apiClient(http.Client client) =>
    ApiClient(baseUrl: 'http://10.15.1.150:8000/api', client: client);

Future<Object?> _capture(Future<void> Function() action) async {
  try {
    await action();
    return null;
  } catch (e) {
    return e;
  }
}

class _DevicesHarness {
  _DevicesHarness({required this.session, required this.room});
  final _FakeSession session;
  final RoomController room;
}

Future<_DevicesHarness> _pumpDevicesScreen(
  WidgetTester tester,
  http.Client client, {
  required _FakeSession session,
}) async {
  final apiClient = _apiClient(client);
  final devices = DevicesController(
    service: DeviceService(client: apiClient),
    assignmentService: AssignmentService(client: apiClient),
  );
  final mediaService = MediaService(client: apiClient);
  final mediaLibrary = MediaLibraryController(
    service: mediaService,
    thumbnails: ThumbnailService(
      service: mediaService,
      cacheDirectory: _tempDir(),
    ),
  );
  final roomService = RoomService(client: apiClient);
  final room = RoomController(service: roomService);
  // La programacion de sala vive en el mismo desplegable maestro.
  final schedule = ScheduleController(service: roomService);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        // El tipo explícito importa: las sesiones falsas son
        // subclases de SessionController y la UI lo consulta por el
        // tipo base.
        ChangeNotifierProvider<SessionController>.value(value: session),
        ChangeNotifierProvider.value(value: devices),
        ChangeNotifierProvider.value(value: mediaLibrary),
        ChangeNotifierProvider.value(value: room),
        ChangeNotifierProvider.value(value: schedule),
      ],
      child: const MaterialApp(home: Scaffold(body: DevicesScreen())),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));

  return _DevicesHarness(session: session, room: room);
}

Directory _tempDir() => Directory.systemTemp.createTempSync('cauce_room_test');

/// Sesion falsa: la capacidad `devices.control` se deriva del rol,
/// igual que el resto de capacidades del frontend.
abstract class _FakeSession extends SessionController {
  _FakeSession({required ApiClient apiClient})
    : super(
        storage: _FakeStorage(),
        authService: AuthService(client: apiClient),
        userService: UserService(client: apiClient),
        apiClient: apiClient,
      );
}

class _AdminSession extends _FakeSession {
  _AdminSession({required super.apiClient});

  @override
  bool get isAdmin => true;
}

class _MediatorSession extends _FakeSession {
  _MediatorSession({required super.apiClient});

  @override
  bool get isAdmin => false;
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
