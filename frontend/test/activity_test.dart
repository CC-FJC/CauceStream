/// Registro de actividad de la sala: el controlador filtra y pagina
/// contra GET /api/activity, y la pestana Actividad renderiza los
/// filtros, las tarjetas de eventos (pantallas y contenido) y el
/// boton de paginacion. Sin el panel demo "Actividad en Vivo de
/// Sala".
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import 'package:cauce_stream/controllers/activity_controller.dart';
import 'package:cauce_stream/controllers/devices_controller.dart';
import 'package:cauce_stream/core/network/api_client.dart';
import 'package:cauce_stream/screens/activities/activities_screen.dart';
import 'package:cauce_stream/services/activity_service.dart';
import 'package:cauce_stream/services/device_service.dart';

const _json = {'content-type': 'application/json'};

/// Pagina de actividad con dos eventos representativos: una pantalla
/// que entra en espera y un cambio de contenido con actor.
String _pageBody({
  required int total,
  int offset = 0,
  int extraEvents = 0,
}) {
  final events = <Map<String, dynamic>>[
    {
      'id': 10 + offset,
      'event_type': 'media_changed',
      'device_uid': 'CAUCE-001',
      'device_name': 'Pantalla Sala Norte',
      'previous_value': '1',
      'new_value': '2',
      'previous_media_name': 'Bucle rio',
      'new_media_name': 'Paisaje sonoro',
      'actor': 'Maria',
      'created_at': '2026-11-21T14:05:00Z',
    },
    {
      'id': 20 + offset,
      'event_type': 'device_state_changed',
      'device_uid': 'CAUCE-001',
      'device_name': 'Pantalla Sala Norte',
      'previous_value': 'active',
      'new_value': 'idle',
      'previous_media_name': null,
      'new_media_name': null,
      'actor': null,
      'created_at': '2026-11-21T13:40:00Z',
    },
    for (var i = 0; i < extraEvents; i++)
      {
        'id': 30 + offset + i,
        'event_type': 'status_changed',
        'device_uid': 'CAUCE-002',
        'device_name': 'Totem Central',
        'previous_value': 'online',
        'new_value': 'offline',
        'previous_media_name': null,
        'new_media_name': null,
        'actor': null,
        'created_at': '2026-11-21T12:00:00Z',
      },
  ];
  return '{"total": $total, "events": ${_encodeJson(events)}}';
}

String _encodeJson(List<Map<String, dynamic>> events) {
  final parts = <String>[];
  for (final event in events) {
    final fields = event.entries
        .map(
          (entry) =>
              '"${entry.key}": ${entry.value == null ? 'null' : (entry.value is num || entry.value is bool ? '${entry.value}' : '"${entry.value}"')}',
        )
        .join(', ');
    parts.add('{$fields}');
  }
  return '[${parts.join(', ')}]';
}

http.Request? _lastActivityRequest(List<http.Request> requests) {
  for (final request in requests.reversed) {
    if (request.url.path == '/api/activity') return request;
  }
  return null;
}

/// Los setters de filtro disparan el refresh sin esperar: esta
/// ayuda deja correr el event loop hasta que la consulta en vuelo
/// queda registrada (el MockClient completa en microtareas).
Future<void> _settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('ActivityController', () {
    test('carga inicial: parsea eventos y total', () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        return http.Response(_pageBody(total: 5), 200, headers: _json);
      });
      final api = ApiClient(baseUrl: 'http://server:8000/api', client: client);
      final controller = ActivityController(
        service: ActivityService(client: api),
      );

      final pending = controller.refresh();
      expect(controller.status, ActivityLoadStatus.loading);
      await pending;

      expect(controller.status, ActivityLoadStatus.ready);
      expect(controller.total, 5);
      expect(controller.hasMore, isTrue);
      expect(controller.events, hasLength(2));
      final change = controller.events.first;
      expect(change.eventType, 'media_changed');
      expect(change.newMediaName, 'Paisaje sonoro');
      expect(change.actor, 'Maria');

      // Sin filtros no se piden tipos explicitos: el backend aplica
      // el conjunto por defecto del modulo.
      final sent = _lastActivityRequest(requests)!;
      expect(sent.url.queryParameters.containsKey('event_types'), isFalse);
      expect(sent.url.queryParameters['offset'], '0');
    });

    test('cargar mas anexa la pagina siguiente y respeta el total',
        () async {
      var calls = 0;
      final client = MockClient((request) async {
        if (request.url.path == '/api/activity') {
          calls++;
          // Dos paginas: la segunda trae solo un evento mas.
          if (calls == 1) return http.Response(_pageBody(total: 3), 200, headers: _json);
          return http.Response(_pageBody(total: 3, offset: 100), 200,
              headers: _json);
        }
        return http.Response('[]', 200, headers: _json);
      });
      final api = ApiClient(baseUrl: 'http://server:8000/api', client: client);
      final controller = ActivityController(
        service: ActivityService(client: api),
      );

      await controller.refresh();
      expect(controller.events, hasLength(2));
      expect(controller.hasMore, isTrue);

      await controller.loadMore();
      expect(calls, 2);
      expect(controller.events, hasLength(4));
      expect(controller.hasMore, isFalse);
      expect(controller.total, 3);
    });

    test('filtros: categoria, dispositivo y rango de fecha viajan en '
        'la consulta', () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        return http.Response(_pageBody(total: 0), 200, headers: _json);
      });
      final api = ApiClient(baseUrl: 'http://server:8000/api', client: client);
      final fixedNow = DateTime(2026, 11, 21, 15, 0);
      final controller = ActivityController(
        service: ActivityService(client: api),
        now: () => fixedNow,
      );

      await controller.refresh();
      controller.filter = ActivityFilter.screens;
      await _settle();

      var sent = _lastActivityRequest(requests)!;
      expect(
        sent.url.queryParameters['event_types'],
        'device_state_changed,status_changed',
      );

      controller.dateRange = ActivityDateRange.today;
      await _settle();
      sent = _lastActivityRequest(requests)!;
      final since = sent.url.queryParameters['since']!;
      // 'Hoy' = medianoche local del dia fijo del reloj inyectado,
      // enviada al servidor en UTC.
      expect(DateTime.parse(since).toLocal(), DateTime(2026, 11, 21));

      controller.deviceUid = 'CAUCE-001';
      await _settle();
      sent = _lastActivityRequest(requests)!;
      expect(sent.url.queryParameters['device_uid'], 'CAUCE-001');

      // La categoria contenido pide solo media_changed.
      controller.filter = ActivityFilter.content;
      await _settle();
      sent = _lastActivityRequest(requests)!;
      expect(sent.url.queryParameters['event_types'], 'media_changed');
    });

    test('fallo sin datos previos -> error; con datos previos -> la '
        'lista se conserva', () async {
      var up = true;
      final client = MockClient((request) async {
        if (!up) throw http.ClientException('servidor caido');
        return http.Response(_pageBody(total: 2), 200, headers: _json);
      });
      final api = ApiClient(baseUrl: 'http://server:8000/api', client: client);
      final controller = ActivityController(
        service: ActivityService(client: api),
      );

      up = false;
      await controller.refresh();
      expect(controller.status, ActivityLoadStatus.error);
      expect(controller.events, isEmpty);

      up = true;
      await controller.refresh();
      expect(controller.status, ActivityLoadStatus.ready);
      expect(controller.events, hasLength(2));

      // Un fallo posterior no vacia lo ya cargado.
      up = false;
      await controller.refresh();
      expect(controller.status, ActivityLoadStatus.ready);
      expect(controller.events, hasLength(2));
      expect(controller.errorMessage, isNotNull);
    });
  });

  group('ActivitiesScreen', () {
    Future<void> pumpScreen(
      WidgetTester tester, {
      required http.Client client,
    }) async {
      final api = ApiClient(baseUrl: 'http://server:8000/api', client: client);
      final activity = ActivityController(
        service: ActivityService(client: api),
      );
      final devices = DevicesController(
        service: DeviceService(client: api),
      );
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: activity),
            ChangeNotifierProvider.value(value: devices),
          ],
          // Igual que en produccion (MainShell envuelve cada pestana
          // en un Scaffold): los chips usan InkWell y necesitan un
          // Material ancestro.
          child: const MaterialApp(
            home: Scaffold(body: ActivitiesScreen()),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('renderiza filtros y tarjetas con la informacion '
        'relevante de cada evento', (tester) async {
      final client = MockClient((request) async {
        if (request.url.path == '/api/activity') {
          return http.Response(_pageBody(total: 2), 200, headers: _json);
        }
        return http.Response('[]', 200, headers: _json);
      });
      await pumpScreen(tester, client: client);

      // La barra nace colapsada: los filtros viven en el panel.
      expect(find.text('Pantallas'), findsNothing);

      await tester.tap(find.byTooltip('Filtros'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Panel de filtros: categoria y rango (dispositivo via picker).
      expect(find.text('Pantallas'), findsOneWidget);
      expect(find.text('Contenido'), findsOneWidget);
      expect(find.text('Todos'), findsWidgets);
      expect(find.text('Hoy'), findsOneWidget);
      await tester.tap(find.text('Listo'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Tarjetas: titulo, dispositivo, descripcion de contenido y
      // actor del cambio.
      expect(find.text('Pantalla en espera'), findsOneWidget);
      expect(find.text('Contenido cambiado'), findsOneWidget);
      expect(find.text('Pantalla Sala Norte'), findsNWidgets(2));
      expect(
        find.text('Ahora reproduce: Paisaje sonoro (antes: Bucle rio)'),
        findsOneWidget,
      );
      expect(find.text('Asignado por Maria'), findsOneWidget);

      // El panel demo "Actividad en Vivo de Sala" ya no existe.
      expect(find.text('Actividad en Vivo de Sala'), findsNothing);
      expect(find.text('Alertas Activas'), findsNothing);
    });

    testWidgets('el chip Contenido filtra por media_changed y el boton '
        'carga la pagina siguiente', (tester) async {
      var calls = 0;
      final client = MockClient((request) async {
        if (request.url.path == '/api/activity') {
          calls++;
          if (calls == 1) {
            return http.Response(_pageBody(total: 5), 200, headers: _json);
          }
          if (calls == 2) {
            // Filtro Contenido: solo eventos de contenido.
            expect(
              request.url.queryParameters['event_types'],
              'media_changed',
            );
            return http.Response(_pageBody(total: 5), 200, headers: _json);
          }
          // Cargar mas: pagina 2.
          expect(request.url.queryParameters['offset'], '2');
          return http.Response(
            _pageBody(total: 5, offset: 100, extraEvents: 1),
            200,
            headers: _json,
          );
        }
        return http.Response('[]', 200, headers: _json);
      });
      await pumpScreen(tester, client: client);

      expect(find.text('Cargar eventos anteriores (3 restantes)'),
          findsOneWidget);

      // El chip Contenido vive en el panel de filtros.
      await tester.tap(find.byTooltip('Filtros'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Contenido'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('Listo'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.text('Cargar eventos anteriores (3 restantes)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // La pagina siguiente se anexa sin duplicar la primera.
      expect(find.text('Totem Central'), findsOneWidget);
      expect(calls, 3);
    });

    testWidgets('registro vacio: estado vacio con los filtros visibles',
        (tester) async {
      final client = MockClient((request) async {
        if (request.url.path == '/api/activity') {
          return http.Response('{"total": 0, "events": []}', 200,
              headers: _json);
        }
        return http.Response('[]', 200, headers: _json);
      });
      await pumpScreen(tester, client: client);

      expect(find.text('Sin eventos en el registro'), findsOneWidget);
      expect(find.text('0 eventos'), findsOneWidget);
    });

    testWidgets('el filtro de dispositivo puede volver a "Todos" '
        '(regresion: un item null del popup nunca selecciona)',
        (tester) async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/activity') {
          return http.Response('{"total": 0, "events": []}', 200,
              headers: _json);
        }
        if (request.url.path == '/api/devices') {
          return http.Response(
            '[{"id": 1, "device_uid": "CAUCE-001", '
            '"name": "Pantalla Sala Norte", "type": "screen", '
            '"status": "online", '
            '"created_at": "2026-11-21T10:00:00Z", '
            '"updated_at": "2026-11-21T10:00:00Z"}]',
            200,
            headers: _json,
          );
        }
        return http.Response('[]', 200, headers: _json);
      });
      await pumpScreen(tester, client: client);

      // El picker de dispositivo vive en el panel de filtros.
      await tester.tap(find.byTooltip('Filtros'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Selecciona un dispositivo del desplegable. Se usan pumps fijos
      // (nunca pumpAndSettle): el punto pulsante del encabezado es una
      // animacion infinita y el settle nunca termina.
      await tester.tap(find.byIcon(Icons.expand_more));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.widgetWithText(PopupMenuItem<String>, 'Todos'),
          findsOneWidget);
      await tester.tap(find.text('Pantalla Sala Norte').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        _lastActivityRequest(requests)?.url.queryParameters['device_uid'],
        'CAUCE-001',
      );

      // ...y puede volver a "Todos": el item del popup (no el chip de
      // categoria, que tambien dice "Todos") limpia el filtro.
      await tester.tap(find.byIcon(Icons.expand_more));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(
        find.widgetWithText(PopupMenuItem<String>, 'Todos'),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final sent = _lastActivityRequest(requests);
      expect(sent, isNotNull);
      expect(sent!.url.queryParameters.containsKey('device_uid'), isFalse);
    });
  });
}
