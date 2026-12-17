// Directorio de servidores (pares Nombre -> URL): siembra de primer
// arranque con AMBAS rutas (Local sala + Tailscale), alta
// normalizada, edicion, borrado del activo bloqueado, activacion con
// persistencia y aplicacion del override de runtime en ApiConfig.
// Todo el almacenamiento es local (nunca el backend) y en pruebas se
// falsea con un mapa en memoria.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:cauce_stream/core/config/api_config.dart';
import 'package:cauce_stream/core/config/server_endpoint.dart';
import 'package:cauce_stream/session/server_directory.dart';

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

/// Directorio ya cargado y sembrado: 'Local sala' (activa) +
/// 'Tailscale'.
Future<(ServerDirectory, _MemStorage)> _loaded() async {
  final storage = _MemStorage();
  final directory = ServerDirectory(storage: storage);
  await directory.load();
  return (directory, storage);
}

void main() {
  setUp(() {
    ApiConfig.setRuntimeServerUrl(null);
  });

  tearDown(() {
    ApiConfig.setRuntimeServerUrl(null);
  });

  group('load: siembra y recuperacion', () {
    test('primer arranque siembra Local sala (activa) y Tailscale',
        () async {
      final (directory, storage) = await _loaded();

      expect(directory.endpoints, hasLength(2));
      expect(directory.endpoints.first.name, 'Local sala');
      expect(directory.endpoints.first.url, ApiConfig.serverLocalUrl);
      expect(directory.endpoints.last.name, 'Tailscale');
      expect(directory.endpoints.last.url, ApiConfig.serverTailscaleUrl);
      // La ruta local queda activa: Tailscale es una opcion, nunca
      // un fallback automatico.
      expect(directory.active!.name, 'Local sala');
      expect(ApiConfig.activeServerUrl, ApiConfig.serverLocalUrl);
      // La siembra queda persistida: el proximo arranque la recupera.
      expect(storage.data['cauce_server_directory'], isNotNull);
      expect(storage.data['cauce_server_active_id'],
          directory.endpoints.first.id);
    });

    test('almacenamiento ilegible re-siembra sin reventar', () async {
      final storage = _MemStorage()
        ..data['cauce_server_directory'] = '{json invalido';
      final directory = ServerDirectory(storage: storage);
      await directory.load();

      expect(directory.endpoints, hasLength(2));
      expect(directory.endpoints.last.name, 'Tailscale');
      expect(directory.active!.name, 'Local sala');
    });

    test('carga recupera los pares y el activo persistidos', () async {
      final (first, storage) = await _loaded();
      await first.activate(first.endpoints.last.id);

      final second = ServerDirectory(storage: storage);
      await second.load();

      expect(second.endpoints, hasLength(2));
      expect(second.active!.name, 'Tailscale');
      expect(second.active!.url, ApiConfig.serverTailscaleUrl);
      // El override de runtime queda aplicado desde el arranque.
      expect(ApiConfig.activeServerUrl, ApiConfig.serverTailscaleUrl);
    });

    test('id activo desconocido cae al primer par de la lista',
        () async {
      final (_, storage) = await _loaded();
      storage.data['cauce_server_active_id'] = 'id-que-no-existe';

      final second = ServerDirectory(storage: storage);
      await second.load();

      expect(second.active!.name, 'Local sala');
    });
  });

  group('load: migracion 8000 -> 8800', () {
    test('reescribe el puerto 8000 de las rutas persistidas del 0.1.0',
        () async {
      // Directorio tal como lo persistia el 0.1.0: puerto viejo del
      // servidor, hoy detras de un puente temporal en el servidor.
      final storage = _MemStorage()
        ..data['cauce_server_directory'] = jsonEncode([
              {
                'id': 'srv-viejo',
                'name': 'Local sala',
                'url': 'http://10.15.1.150:8000',
              },
              {
                'id': 'srv-tail',
                'name': 'Tailscale',
                'url': 'http://100.126.206.87:8000',
              },
            ])
        ..data['cauce_server_active_id'] = 'srv-viejo';

      final directory = ServerDirectory(storage: storage);
      await directory.load();

      expect(directory.active!.url, 'http://10.15.1.150:8800');
      expect(directory.endpoints.last.url, 'http://100.126.206.87:8800');
      // El override de runtime queda aplicado con el puerto migrado.
      expect(ApiConfig.activeServerUrl, 'http://10.15.1.150:8800');
      // La migracion queda persistida para el proximo arranque.
      final persisted =
          jsonDecode(storage.data['cauce_server_directory']!) as List;
      expect(persisted.first['url'], 'http://10.15.1.150:8800');
    });

    test('no toca rutas con otros puertos', () async {
      final storage = _MemStorage()
        ..data['cauce_server_directory'] = jsonEncode([
              {
                'id': 'srv-a',
                'name': 'Local sala',
                'url': 'http://10.15.1.150:8800',
              },
              {
                'id': 'srv-b',
                'name': 'Pruebas',
                'url': 'http://10.0.0.9:9000',
              },
            ])
        ..data['cauce_server_active_id'] = 'srv-a';

      final directory = ServerDirectory(storage: storage);
      await directory.load();

      expect(directory.endpoints.first.url, 'http://10.15.1.150:8800');
      expect(directory.endpoints.last.url, 'http://10.0.0.9:9000');
    });
  });

  group('add: alta de pares', () {
    test('normaliza esquema y barra final', () async {
      final (directory, _) = await _loaded();

      final endpoint = await directory.add(
        name: 'Oficina',
        url: '10.0.0.9:8000/',
      );

      expect(endpoint.url, 'http://10.0.0.9:8000');
      expect(directory.endpoints, hasLength(3));
    });

    test('rechaza direcciones invalidas', () async {
      final (directory, _) = await _loaded();

      expect(
        () => directory.add(name: 'Roto', url: 'ht tp://x'),
        throwsFormatException,
      );
      expect(directory.endpoints, hasLength(2));
    });

    test('rechaza nombre vacio', () async {
      final (directory, _) = await _loaded();

      expect(
        () => directory.add(name: '   ', url: '10.15.1.150:8000'),
        throwsFormatException,
      );
      expect(directory.endpoints, hasLength(2));
    });

    test('rechaza nombre duplicado, incluido el sembrado (insensible'
        ' a mayusculas)', () async {
      final (directory, _) = await _loaded();

      expect(
        () => directory.add(name: '  tailscale  ', url: '10.0.0.2:8000'),
        throwsFormatException,
      );
      expect(directory.endpoints, hasLength(2));
    });
  });

  group('edit: edicion de pares', () {
    test('renombra y mantiene el id', () async {
      final (directory, _) = await _loaded();
      final seeded = directory.endpoints.first;

      await directory.edit(seeded.id, name: 'Servidor de sala');

      expect(directory.endpoints.first.id, seeded.id);
      expect(directory.endpoints.first.name, 'Servidor de sala');
    });

    test('rechaza un nombre que ya pertenece a otro par', () async {
      final (directory, _) = await _loaded();
      final seeded = directory.endpoints.first;

      expect(
        () => directory.edit(seeded.id, name: 'tailscale'),
        throwsFormatException,
      );
    });

    test('editar la URL del par ACTIVO re-apunta el servidor en runtime',
        () async {
      final (directory, _) = await _loaded();
      final seeded = directory.endpoints.first;

      var activeChanged = 0;
      directory.onActiveChanged = () => activeChanged++;

      await directory.edit(seeded.id, url: '100.126.206.87:8000');

      expect(ApiConfig.activeServerUrl, 'http://100.126.206.87:8000');
      expect(activeChanged, 1);
      expect(directory.activeUrl, 'http://100.126.206.87:8000');
    });

    test('editar un par inactivo no toca el override', () async {
      final (directory, _) = await _loaded();
      final tailscale = directory.endpoints.last;

      await directory.edit(tailscale.id, url: '10.0.0.9:8000');

      // El activo sigue siendo el servidor sembrado local.
      expect(ApiConfig.activeServerUrl, ApiConfig.serverLocalUrl);
    });
  });

  group('remove: borrado de pares', () {
    test('elimina un par inactivo y persiste', () async {
      final (directory, storage) = await _loaded();
      final tailscale = directory.endpoints.last;

      await directory.remove(tailscale.id);

      expect(directory.endpoints, hasLength(1));
      expect(directory.endpoints.single.name, 'Local sala');
      final persisted =
          jsonDecode(storage.data['cauce_server_directory']!) as List;
      expect(persisted, hasLength(1));
    });

    test('impide eliminar el par activo', () async {
      final (directory, _) = await _loaded();
      final seeded = directory.endpoints.first;

      expect(() => directory.remove(seeded.id), throwsStateError);
      expect(directory.endpoints, hasLength(2));
    });
  });

  group('activate: activacion de pares', () {
    test('persiste, aplica el override y notifica', () async {
      final (directory, storage) = await _loaded();
      final tailscale = directory.endpoints.last;

      var notified = 0;
      var activeChanged = 0;
      directory.addListener(() => notified++);
      directory.onActiveChanged = () => activeChanged++;

      await directory.activate(tailscale.id);

      expect(directory.activeId, tailscale.id);
      expect(storage.data['cauce_server_active_id'], tailscale.id);
      expect(ApiConfig.activeServerUrl, ApiConfig.serverTailscaleUrl);
      expect(notified, 1);
      expect(activeChanged, 1);
    });

    test('reactivar el mismo par es un no-op', () async {
      final (directory, _) = await _loaded();
      final seeded = directory.endpoints.first;

      var notified = 0;
      directory.addListener(() => notified++);
      await directory.activate(seeded.id);

      expect(notified, 0);
      expect(directory.activeId, seeded.id);
    });

    test('id desconocido lanza', () async {
      final (directory, _) = await _loaded();

      expect(() => directory.activate('no-existe'), throwsStateError);
    });
  });

  group('ServerEndpoint: normalizacion y validacion', () {
    test('acepta host:puerto, con esquema y sin barra final', () {
      expect(ServerEndpoint.tryNormalizeUrl('10.15.1.150:8000'),
          'http://10.15.1.150:8000');
      expect(ServerEndpoint.tryNormalizeUrl('http://10.15.1.150:8000/'),
          'http://10.15.1.150:8000');
      expect(ServerEndpoint.tryNormalizeUrl('https://cauce.tail1234.net'),
          isNotNull);
      expect(ServerEndpoint.tryNormalizeUrl('no-es-una-url:::'), isNull);
      expect(ServerEndpoint.tryNormalizeUrl(''), isNull);
      expect(ServerEndpoint.tryNormalizeUrl('ftp://10.15.1.150:8000'), isNull);
      // Espacios internos: una direccion nunca los contiene (Uri
      // aceptaria frases sueltas por flexibilidad).
      expect(ServerEndpoint.tryNormalizeUrl('dirección que no es url'),
          isNull);
      expect(ServerEndpoint.tryNormalizeUrl('10.15.1.150:80 00'), isNull);
    });

    test('errores legibles para la UI', () {
      expect(ServerEndpoint.urlError(''), isNotNull);
      expect(ServerEndpoint.urlError('10.15.1.150:8000'), isNull);
      expect(ServerEndpoint.nameError('  '), isNotNull);
      expect(ServerEndpoint.nameError(' Tailscale '), isNull);
    });
  });
}
