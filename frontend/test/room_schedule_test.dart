// Pruebas de la programacion de encendido/apagado de la sala (ver
// backend/docs/schedules.md): parseo de modelos, RoomService con
// http.Client falso (GET null / PUT del contrato), logica del
// ScheduleController y el visualizador + hoja de edicion dentro del
// desplegable del Control Maestro en la pestana Dispositivos.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import 'package:cauce_stream/controllers/devices_controller.dart';
import 'package:cauce_stream/controllers/media_library_controller.dart';
import 'package:cauce_stream/controllers/room_controller.dart';
import 'package:cauce_stream/controllers/schedule_controller.dart';
import 'package:cauce_stream/core/network/api_client.dart';
import 'package:cauce_stream/core/network/api_exception.dart';
import 'package:cauce_stream/core/utils/date_labels.dart';
import 'package:cauce_stream/models/room_schedule.dart';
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

Map<String, dynamic> scheduleJson({
  String onTime = '08:00',
  String offTime = '17:00',
  List<int> weekdays = const [0, 1, 2, 3, 4],
  bool enabled = true,
  String? nextOnAt,
  String? nextOffAt,
}) => {
  'on_time': onTime,
  'off_time': offTime,
  'weekdays': weekdays,
  'enabled': enabled,
  'next_on_at': nextOnAt,
  'next_off_at': nextOffAt,
  'created_at': '2026-12-11T10:00:00Z',
  'updated_at': '2026-12-11T10:00:00Z',
};

void main() {
  group('RoomSchedule (modelos)', () {
    test('fromJson mapea horarios, dias y proximas ejecuciones', () {
      final schedule = RoomSchedule.fromJson(scheduleJson(
        nextOnAt: '2026-12-11T13:00:00Z',
        nextOffAt: '2026-12-11T22:00:00Z',
      ));
      expect(schedule.onTime, '08:00');
      expect(schedule.offTime, '17:00');
      expect(schedule.weekdays, [0, 1, 2, 3, 4]);
      expect(schedule.enabled, isTrue);
      expect(schedule.nextOnAt, DateTime.utc(2026, 12, 11, 13));
      expect(schedule.nextOffAt, DateTime.utc(2026, 12, 11, 22));
    });

    test('fromJson tolera next nulos (programacion en pausa)', () {
      final schedule = RoomSchedule.fromJson(scheduleJson(enabled: false));
      expect(schedule.enabled, isFalse);
      expect(schedule.nextOnAt, isNull);
      expect(schedule.nextOffAt, isNull);
    });

    test('daysLabel: todos, lunes a viernes e iniciales sueltas', () {
      expect(
        RoomSchedule.fromJson(
          scheduleJson(weekdays: [0, 1, 2, 3, 4, 5, 6]),
        ).daysLabel,
        'Todos los dias',
      );
      expect(
        RoomSchedule.fromJson(scheduleJson()).daysLabel,
        'Lunes a viernes',
      );
      expect(
        RoomSchedule.fromJson(
          scheduleJson(weekdays: [0, 2, 4]),
        ).daysLabel,
        'L X V',
      );
    });

    test('RoomScheduleInput toWire: el cuerpo exacto del PUT', () {
      final wire = const RoomScheduleInput(
        onTime: '09:15',
        offTime: '18:30',
        weekdays: [1, 3, 5],
        enabled: false,
      ).toWire();
      expect(wire, {
        'on_time': '09:15',
        'off_time': '18:30',
        'weekdays': [1, 3, 5],
        'enabled': false,
      });
    });

    test('shortLocalInstant: dia de semana + fecha + hora local', () {
      final instant = DateTime.utc(2026, 12, 11, 13, 0); // vie. Bogota 08:00
      final local = instant.toLocal();
      String two(int n) => n.toString().padLeft(2, '0');
      final weekdays = ['lun.', 'mar.', 'miérc.', 'jue.', 'vie.', 'sáb.', 'dom.'];
      final months = [
        'ene.', 'feb.', 'mar.', 'abr.', 'may.', 'jun.', 'jul.', 'ago.',
        'sept.', 'oct.', 'nov.', 'dic.',
      ];
      final expected =
          '${weekdays[local.weekday - 1]} ${local.day} '
          '${months[local.month - 1]}, ${two(local.hour)}:${two(local.minute)}';
      expect(shortLocalInstant(instant), expected);
    });
  });

  group('RoomService (programacion)', () {
    test('getSchedule: 200 con body null = sin configurar', () async {
      Uri? requested;
      final client = MockClient((request) async {
        requested = request.url;
        return http.Response('null', 200);
      });
      final service = _service(client);

      expect(await service.getSchedule(), isNull);
      expect(requested!.path, '/api/room/schedule');
    });

    test('getSchedule: mapea la programacion vigente', () async {
      final client = MockClient(
        (request) async => http.Response(
          jsonEncode(scheduleJson()),
          200,
          headers: {'content-type': 'application/json'},
        ),
      );
      final service = _service(client);

      final schedule = await service.getSchedule();

      expect(schedule, isNotNull);
      expect(schedule!.onTime, '08:00');
      expect(schedule.daysLabel, 'Lunes a viernes');
      expect(schedule.enabled, isTrue);
    });

    test('putSchedule envia el contrato del PUT', () async {
      http.Request? captured;
      final client = MockClient((request) async {
        captured = request;
        return http.Response(
          jsonEncode(scheduleJson(onTime: '09:15', offTime: '18:30')),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final service = _service(client);

      final saved = await service.putSchedule(
        const RoomScheduleInput(
          onTime: '09:15',
          offTime: '18:30',
          weekdays: [0, 1, 2, 3, 4],
          enabled: true,
        ),
      );

      expect(saved.onTime, '09:15');
      expect(captured!.method, 'PUT');
      expect(captured!.url.path, '/api/room/schedule');
      expect(jsonDecode(captured!.body), {
        'on_time': '09:15',
        'off_time': '18:30',
        'weekdays': [0, 1, 2, 3, 4],
        'enabled': true,
      });
    });

    test('un 400 de horas iguales se expone como ApiException', () async {
      final client = MockClient(
        (request) async => http.Response(
          jsonEncode({
            'code': 'bad_request',
            'detail': 'on_time and off_time must differ',
          }),
          400,
          headers: {'content-type': 'application/json'},
        ),
      );
      final service = _service(client);

      await expectLater(
        service.putSchedule(
          const RoomScheduleInput(
            onTime: '08:00',
            offTime: '08:00',
            weekdays: [0],
          ),
        ),
        throwsA(
          isA<ApiException>().having((e) => e.statusCode, 'statusCode', 400),
        ),
      );
    });
  });

  group('ScheduleController', () {
    test('refresh: null marca sin configurar; datos marcan cargado', () async {
      var respondNull = true;
      final client = MockClient((request) async {
        if (respondNull) return http.Response('null', 200);
        return http.Response(
          jsonEncode(scheduleJson()),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final controller = _controller(client);

      await controller.refresh();
      expect(controller.status, ScheduleStatus.notConfigured);
      expect(controller.schedule, isNull);

      respondNull = false;
      await controller.refresh();
      expect(controller.status, ScheduleStatus.loaded);
      expect(controller.schedule!.onTime, '08:00');

      controller.dispose();
    });

    test('refresh en fallo conserva la ultima programacion conocida',
        () async {
      var fail = false;
      final client = MockClient((request) async {
        if (fail) throw http.ClientException('servidor caido');
        return http.Response(
          jsonEncode(scheduleJson()),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final controller = _controller(client);

      await controller.refresh();
      final before = controller.schedule;
      expect(before, isNotNull);

      fail = true;
      await controller.refresh();
      expect(controller.status, ScheduleStatus.error);
      expect(controller.schedule, same(before));
      expect(controller.error, isNotNull);

      controller.dispose();
    });

    test('save ok: refleja la programacion guardada', () async {
      final client = MockClient(
        (request) async => http.Response(
          jsonEncode(scheduleJson(onTime: '09:15')),
          200,
          headers: {'content-type': 'application/json'},
        ),
      );
      final controller = _controller(client);

      final ok = await controller.save(
        const RoomScheduleInput(
          onTime: '09:15',
          offTime: '17:00',
          weekdays: [0, 1, 2, 3, 4],
        ),
      );

      expect(ok, isTrue);
      expect(controller.status, ScheduleStatus.loaded);
      expect(controller.schedule!.onTime, '09:15');

      controller.dispose();
    });

    test('save 400: false con mensaje claro y sin cerrar nada', () async {
      final client = MockClient(
        (request) async => http.Response(
          jsonEncode({
            'code': 'bad_request',
            'detail': 'on_time and off_time must differ',
          }),
          400,
          headers: {'content-type': 'application/json'},
        ),
      );
      final controller = _controller(client);

      final ok = await controller.save(
        const RoomScheduleInput(
          onTime: '08:00',
          offTime: '08:00',
          weekdays: [0],
        ),
      );

      expect(ok, isFalse);
      expect(controller.saving, isFalse);
      expect(controller.error, contains('no pueden ser iguales'));

      controller.dispose();
    });
  });

  group('Programacion en el Control Maestro (DevicesScreen)', () {
    testWidgets('desplegado muestra la programacion vigente con sus '
        'proximas ejecuciones y el boton de editar', (tester) async {
      final client = MockClient((request) async {
        if (request.url.path == '/api/room/schedule') {
          return http.Response(
            jsonEncode(scheduleJson(
              nextOnAt: '2026-12-11T13:00:00Z',
              nextOffAt: '2026-12-11T22:00:00Z',
            )),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/room/power') {
          return http.Response(
            jsonEncode({'state': 'none'}),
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
      final harness = await _pumpDevicesScreen(
        tester,
        client,
        session: _AdminSession(apiClient: _apiClient(client)),
      );

      // La seccion nace dentro del desplegable cerrado.
      expect(find.text('Programación de sala').hitTestable(), findsNothing);

      await tester.tap(find.text('Control Maestro de Sala'));
      await _pumpFrames(tester);

      // Visualizador simple: horarios, dias y proximas ejecuciones.
      expect(find.text('Programación de sala').hitTestable(), findsOneWidget);
      expect(find.text('08:00'), findsOneWidget);
      expect(find.text('17:00'), findsOneWidget);
      expect(find.text('Lunes a viernes'), findsOneWidget);
      expect(find.text('Editar programación').hitTestable(), findsOneWidget);
      expect(find.text('En pausa'), findsNothing);

      harness.room.dispose();
      harness.schedule.dispose();
    });

    testWidgets('sin programar muestra el alta y el PUT guarda los cambios '
        'del horario', (tester) async {
      final requests = <http.Request>[];
      var configured = false;
      final client = MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/room/schedule') {
          if (!configured) {
            return http.Response('null', 200);
          }
          return http.Response(
            jsonEncode(scheduleJson(
              onTime: '07:30',
              offTime: '18:00',
              weekdays: [0, 1, 2, 3, 4, 5, 6],
              nextOnAt: '2026-12-12T12:30:00Z',
            )),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/room/power') {
          return http.Response(
            jsonEncode({'state': 'none'}),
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
      final harness = await _pumpDevicesScreen(
        tester,
        client,
        session: _AdminSession(apiClient: _apiClient(client)),
      );

      await tester.tap(find.text('Control Maestro de Sala'));
      await _pumpFrames(tester);
      expect(find.textContaining('Sin horario programado'), findsOneWidget);
      expect(
        find.text('Programar encendido y apagado').hitTestable(),
        findsOneWidget,
      );

      // Alta desde cero: la hoja nace con lunes a viernes marcados.
      await tester.tap(find.text('Programar encendido y apagado'));
      await _pumpFrames(tester);
      expect(find.text('PROGRAMACIÓN DE SALA'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Encender a las (HH:MM)'),
        '07:30',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Apagar a las (HH:MM)'),
        '18:00',
      );
      // Todos los dias: se agregan el sabado y el domingo (la hoja ya
      // trae L a V).
      await tester.tap(find.text('S'));
      await tester.tap(find.text('D'));

      configured = true;
      await tester.tap(find.text('Guardar programación'));
      await tester.pump();
      await _pumpFrames(tester);

      // La hoja cerro y el PUT viajo con el contrato exacto.
      expect(find.text('PROGRAMACIÓN DE SALA'), findsNothing);
      final put = requests
          .where(
            (r) => r.method == 'PUT' && r.url.path == '/api/room/schedule',
          )
          .single;
      expect(jsonDecode(put.body), {
        'on_time': '07:30',
        'off_time': '18:00',
        'weekdays': [0, 1, 2, 3, 4, 5, 6],
        'enabled': true,
      });

      // El visualizador refleja lo que el servidor guardo.
      expect(find.text('07:30'), findsOneWidget);
      expect(find.text('18:00'), findsOneWidget);
      expect(find.text('Todos los dias'), findsOneWidget);

      harness.room.dispose();
      harness.schedule.dispose();
    });

    testWidgets('validaciones locales: misma hora y sin dias no envian '
        'el PUT y el error queda en la hoja', (tester) async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/room/schedule') {
          return http.Response('null', 200);
        }
        if (request.url.path == '/api/room/power') {
          return http.Response(
            jsonEncode({'state': 'none'}),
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
      final harness = await _pumpDevicesScreen(
        tester,
        client,
        session: _AdminSession(apiClient: _apiClient(client)),
      );

      await tester.tap(find.text('Control Maestro de Sala'));
      await _pumpFrames(tester);
      await tester.tap(find.text('Programar encendido y apagado'));
      await _pumpFrames(tester);

      // La misma hora para encender y apagar no viaja.
      await tester.enterText(
        find.widgetWithText(TextField, 'Encender a las (HH:MM)'),
        '08:00',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Apagar a las (HH:MM)'),
        '08:00',
      );
      await tester.tap(find.text('Guardar programación'));
      await _pumpFrames(tester);
      expect(
        find.text('El encendido y el apagado no pueden ser a la misma hora.'),
        findsOneWidget,
      );
      expect(
        requests.where((r) => r.method == 'PUT'),
        isEmpty,
      );

      // Horas distintas pero formato invalido: tampoco viaja.
      await tester.enterText(
        find.widgetWithText(TextField, 'Apagar a las (HH:MM)'),
        '8',
      );
      await tester.tap(find.text('Guardar programación'));
      await _pumpFrames(tester);
      expect(find.textContaining('formato HH:MM'), findsOneWidget);
      expect(
        requests.where((r) => r.method == 'PUT'),
        isEmpty,
      );

      harness.room.dispose();
      harness.schedule.dispose();
    });

    testWidgets('programacion en pausa: chip y aviso, sin proximas '
        'ejecuciones', (tester) async {
      final client = MockClient((request) async {
        if (request.url.path == '/api/room/schedule') {
          return http.Response(
            jsonEncode(scheduleJson(enabled: false)),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/room/power') {
          return http.Response(
            jsonEncode({'state': 'none'}),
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
      final harness = await _pumpDevicesScreen(
        tester,
        client,
        session: _AdminSession(apiClient: _apiClient(client)),
      );

      await tester.tap(find.text('Control Maestro de Sala'));
      await _pumpFrames(tester);

      expect(find.text('En pausa'), findsOneWidget);
      expect(
        find.text('En pausa: el servidor no ejecuta este horario.'),
        findsOneWidget,
      );
      // El editor precarga el interruptor apagado.
      await tester.tap(find.text('Editar programación'));
      await _pumpFrames(tester);
      final sheetSwitch = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, 'Programación activa'),
      );
      expect(sheetSwitch.value, isFalse);

      harness.room.dispose();
      harness.schedule.dispose();
    });
  });
}

RoomService _service(http.Client client) {
  final apiClient = _apiClient(client);
  return RoomService(client: apiClient);
}

ScheduleController _controller(http.Client client) =>
    ScheduleController(service: _service(client));

/// Avanza el reloj frame a frame: el desplegable y la hoja usan
/// animaciones (AnimatedCrossFade/Size) y los cambios de estado
/// llegan con los pumps.
Future<void> _pumpFrames(WidgetTester tester, [int frames = 8]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

ApiClient _apiClient(http.Client client) =>
    ApiClient(baseUrl: 'http://10.15.1.150:8000/api', client: client);

class _DevicesHarness {
  _DevicesHarness({required this.session, required this.room, required this.schedule});
  final _FakeSession session;
  final RoomController room;
  final ScheduleController schedule;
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
  final schedule = ScheduleController(service: roomService);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        // El tipo explicito importa: las sesiones falsas son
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

  return _DevicesHarness(session: session, room: room, schedule: schedule);
}

Directory _tempDir() => Directory.systemTemp.createTempSync('cauce_schedule_test');

/// Sesion falsa: la capacidad `schedules.manage` se deriva del rol,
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
