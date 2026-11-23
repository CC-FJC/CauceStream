// Conmutacion de servidor en runtime: ApiClient redirige sus
// peticiones siguientes con setBaseUrl (misma instancia compartida),
// ConnectivityService re-deriva la URL de salud en cada sonda sigui
// el override de ApiConfig, y ConnectivityController.refresh() son-
// dea al instante tras el cambio sin esperar al ciclo periodico.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:cauce_stream/controllers/connectivity_controller.dart';
import 'package:cauce_stream/core/config/api_config.dart';
import 'package:cauce_stream/core/network/api_client.dart';
import 'package:cauce_stream/services/connectivity_service.dart';

const _okBody = '{"status": "ok"}';

void main() {
  // ConnectivityController observa el ciclo de vida de la app:
  // el binding debe existir incluso en los tests unitarios.
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    ApiConfig.setRuntimeServerUrl(null);
  });

  tearDown(() {
    ApiConfig.setRuntimeServerUrl(null);
  });

  group('ApiClient.setBaseUrl', () {
    test('redirige las peticiones siguientes a la nueva base',
        () async {
      final requests = <Uri>[];
      final client = ApiClient(
        client: MockClient((request) async {
          requests.add(request.url);
          return http.Response('{}', 200);
        }),
        baseUrl: 'http://viejo:1/api',
      );

      await client.get('/x');
      expect(requests.single.toString(), 'http://viejo:1/api/x');

      client.setBaseUrl('http://10.15.1.150:8000/api');
      await client.get('/y');

      expect(
        requests.last.toString(),
        'http://10.15.1.150:8000/api/y',
      );
    });

    test('ignora cadenas vacias y asignaciones redundantes', () {
      final client = ApiClient(
        client: MockClient((request) async => http.Response('{}', 200)),
        baseUrl: 'http://10.15.1.150:8000/api',
      );

      client.setBaseUrl('');
      expect(client.baseUrl, 'http://10.15.1.150:8000/api');
      client.setBaseUrl('  http://10.15.1.150:8000/api  ');
      expect(client.baseUrl, 'http://10.15.1.150:8000/api');
    });
  });

  group('ConnectivityService: destino por sonda', () {
    test('sin serverUrl sondea la URL activa y sigue al override',
        () async {
      final requests = <Uri>[];
      final service = ConnectivityService(
        client: MockClient((request) async {
          requests.add(request.url);
          return http.Response(_okBody, 200);
        }),
      );

      // Antes del override: default de compilacion.
      expect(service.healthUrl,
          '${ApiConfig.serverLocalUrl}/api${ApiConfig.healthPath}');
      await service.check();
      expect(
        requests.single.toString(),
        '${ApiConfig.serverLocalUrl}/api/health',
      );

      // Con override: la MISMA instancia sondea la URL nueva sin
      // recrearse.
      ApiConfig.setRuntimeServerUrl('http://100.126.206.87:8000');
      expect(service.healthUrl, 'http://100.126.206.87:8000/api/health');
      await service.check();
      expect(
        requests.last.toString(),
        'http://100.126.206.87:8000/api/health',
      );
    });

    test('un serverUrl explicito sigue fijo (sonda dedicada)', () {
      final service = ConnectivityService(
        client: MockClient(
          (request) async => http.Response(_okBody, 200),
        ),
        serverUrl: 'http://10.15.1.150:8000',
      );
      ApiConfig.setRuntimeServerUrl('http://100.126.206.87:8000');

      expect(
        service.healthUrl,
        'http://10.15.1.150:8000/api${ApiConfig.healthPath}',
      );
    });
  });

  group('ConnectivityController.refresh', () {
    test('sondea de inmediato sin esperar al ciclo periodico', () async {
      ApiConfig.setRuntimeServerUrl('http://a:8000');
      var calls = 0;
      final controller = ConnectivityController(
        service: ConnectivityService(
          client: MockClient((request) async {
            calls++;
            return http.Response(_okBody, 200);
          }),
        ),
        interval: const Duration(seconds: 999),
      );
      addTearDown(controller.dispose);

      await Future<void>.delayed(const Duration(milliseconds: 100));
      final afterStart = calls; // sonda inicial del constructor.
      expect(controller.status, LanStatus.active);

      controller.refresh();
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(calls, afterStart + 1);
    });

    test('el estado reacciona al cambiar de servidor', () async {
      final controller = ConnectivityController(
        service: ConnectivityService(
          client: MockClient((request) async {
            if (request.url.host == '100.126.206.87') {
              throw const SocketException('Connection refused');
            }
            return http.Response(_okBody, 200);
          }),
          // Sin serverUrl: sigue al override en cada sonda.
        ),
        interval: const Duration(seconds: 999),
      );
      addTearDown(controller.dispose);

      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(controller.status, LanStatus.active);

      ApiConfig.setRuntimeServerUrl('http://100.126.206.87:8000');
      controller.refresh();
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(controller.status, LanStatus.off);
    });
  });
}
