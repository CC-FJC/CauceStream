/// Directorio de servidores Cauce: pares Nombre -> URL.
///
/// Toda la gestion es LOCAL al dispositivo (almacenamiento seguro):
/// el backend no conoce ni guarda este directorio. Al primer
/// arranque se siembran las dos rutas por defecto de [ApiConfig]
/// ('Local sala' y 'Tailscale', activa la local); desde la UI el
/// usuario agrega o edita mas pares y activa el que quiera sin
/// recompilar.
///
/// Al cargar y al cambiar el par activo, el directorio escribe el
/// override de runtime de [ApiConfig] (es su unico escritor):
/// clientes, sondeo de salud y tooltips derivan de ahi. `main()`
/// conecta [onActiveChanged] para redirigir el [ApiClient] y
/// re-sondear la conectividad.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/config/api_config.dart';
import '../core/config/server_endpoint.dart';

/// Persistencia del directorio. Interfaz minima para poder
/// falsearla en pruebas.
abstract class ServerDirectoryStorage {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Implementacion por defecto: almacenamiento seguro del
/// dispositivo (mismo mecanismo que la sesion).
class SecureServerDirectoryStorage implements ServerDirectoryStorage {
  const SecureServerDirectoryStorage({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class ServerDirectory extends ChangeNotifier {
  ServerDirectory({ServerDirectoryStorage? storage})
    : _storage = storage ?? const SecureServerDirectoryStorage();

  /// Nombres de los pares sembrados en el primer arranque.
  static const _defaultName = 'Local sala';
  static const _tailscaleName = 'Tailscale';

  static const _listKey = 'cauce_server_directory';
  static const _activeKey = 'cauce_server_active_id';

  final ServerDirectoryStorage _storage;

  /// Lo conecta `main()`: se invoca cada vez que cambia la URL del
  /// servidor activo (activacion o edicion del par activo), con la
  /// interfaz ya redirigida via [ApiConfig].
  VoidCallback? onActiveChanged;

  List<ServerEndpoint> _endpoints = const [];
  String? _activeId;

  /// Pares registrados (inmutable para la UI).
  List<ServerEndpoint> get endpoints => List.unmodifiable(_endpoints);

  /// Id del par activo; nunca null tras [load] (invariante: siempre
  /// hay un activo mientras haya pares, y nunca se eliminan todos).
  String? get activeId => _activeId;

  /// Par activo, o null si el directorio esta vacio.
  ServerEndpoint? get active => _endpoints
      .where((e) => e.id == _activeId)
      .firstOrNull;

  /// URL del servidor activo. Sin pares (directorio vacio por un
  /// almacenamiento corrupto re-sembrado) cae al default de
  /// compilacion.
  String get activeUrl => active?.url ?? ApiConfig.serverLocalUrl;

  /// ¿Existe ya un par con ese nombre? (comparacion insensible a
  /// mayusculas; [excludeId] ignora el propio par al editar).
  bool hasName(String name, {String? excludeId}) {
    final clean = name.trim().toLowerCase();
    return _endpoints.any(
      (e) => e.id != excludeId && e.name.trim().toLowerCase() == clean,
    );
  }

  /// Carga el directorio del almacenamiento. Primer arranque o datos
  /// ilegibles: siembra 'Local sala' con la URL local por defecto.
  /// Siempre deja aplicada la URL activa en [ApiConfig].
  Future<void> load() async {
    try {
      final raw = await _storage.read(_listKey);
      if (raw == null || raw.trim().isEmpty) {
        await _seed();
        return;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        await _seed();
        return;
      }
      final loaded = <ServerEndpoint>[];
      for (final item in decoded) {
        if (item is Map<String, dynamic>) {
          var endpoint = ServerEndpoint.fromJson(item);
          final migrated = _migrateUrl(endpoint.url);
          if (migrated != endpoint.url) {
            endpoint = endpoint.copyWith(url: migrated);
            debugPrint('[Cauce] ruta migrada al puerto 8800: $migrated');
          }
          loaded.add(endpoint);
        }
      }
      if (loaded.isEmpty) {
        await _seed();
        return;
      }
      _endpoints = loaded;
      final savedActive = await _storage.read(_activeKey);
      _activeId = loaded.any((e) => e.id == savedActive)
          ? savedActive
          : loaded.first.id;
      await _persist();
      ApiConfig.setRuntimeServerUrl(activeUrl);
    } catch (e) {
      debugPrint('[Cauce] directorio de servidores ilegible: $e');
      await _seed();
    }
  }

  /// Migracion 8000 -> 8800 del directorio persistido: el puerto
  /// nativo del servidor es el 8800 y el 8000 solo vive en un puente
  /// TCP temporal del servidor mientras se reinstala la flota (ver
  /// `dist/README.md`). Las instalaciones que vienen del 0.1.0
  /// guardaron rutas con el puerto viejo: al cargar se reescriben
  /// para que ningun par siga apuntando al puente cuando este se
  /// retire. Solo reescribe el puerto 8000; el resto de la URL
  /// (host, esquema, ruta) queda tal cual la escribio el usuario.
  static String _migrateUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasPort || uri.port != 8000) return url;
    return uri.replace(port: 8800).toString();
  }

  /// Siembra del primer arranque: 'Local sala' (activa) y, cuando la
  /// compilacion la trae, 'Tailscale' con la IP del tailnet de la
  /// sala. Las instalaciones frescas nacen con ambas rutas listas;
  /// siempre queda activa la local, la de Tailscale es una opcion a
  /// un toque de distancia.
  Future<void> _seed() async {
    final seeded = <ServerEndpoint>[
      ServerEndpoint(
        id: _newId(),
        name: _defaultName,
        url: ApiConfig.serverLocalUrl,
      ),
    ];
    final tailscale = ApiConfig.serverTailscaleUrl.trim();
    if (tailscale.isNotEmpty) {
      seeded.add(
        ServerEndpoint(id: _newId(), name: _tailscaleName, url: tailscale),
      );
    }
    _endpoints = seeded;
    _activeId = seeded.first.id;
    await _persist();
    ApiConfig.setRuntimeServerUrl(seeded.first.url);
    debugPrint(
      '[Cauce] directorio de servidores sembrado: '
      '${seeded.map((e) => '${e.name} -> ${e.url}').join(', ')}',
    );
  }

  /// Registra un par nuevo y lo persiste. Validaciones por dominio
  /// (nombre no vacio y unico, URL normalizable) ademas de las de la
  /// UI.
  Future<ServerEndpoint> add({
    required String name,
    required String url,
  }) async {
    final cleanName = _cleanName(name);
    if (cleanName.isEmpty) {
      throw const FormatException('Ingresa un nombre para la ruta.');
    }
    if (hasName(cleanName)) {
      throw FormatException('Ya existe una ruta llamada "$cleanName".');
    }
    final endpoint = ServerEndpoint(
      id: _newId(),
      name: cleanName,
      url: ServerEndpoint.normalizeUrl(url),
    );
    _endpoints = [..._endpoints, endpoint];
    await _persist();
    notifyListeners();
    return endpoint;
  }

  /// Edita un par existente (nombre y/o URL, ya normalizada). Editar
  /// la URL del par ACTIVO re-apunta el servidor en runtime.
  Future<void> edit(String id, {String? name, String? url}) async {
    final index = _endpoints.indexWhere((e) => e.id == id);
    if (index == -1) {
      throw StateError('Esa ruta ya no existe en el directorio.');
    }
    var updated = _endpoints[index];
    if (name != null) {
      final cleanName = _cleanName(name);
      if (cleanName.isEmpty) {
        throw const FormatException('Ingresa un nombre para la ruta.');
      }
      if (hasName(cleanName, excludeId: id)) {
        throw FormatException('Ya existe una ruta llamada "$cleanName".');
      }
      updated = updated.copyWith(name: cleanName);
    }
    if (url != null && url.trim().isNotEmpty) {
      updated = updated.copyWith(url: ServerEndpoint.normalizeUrl(url));
    }
    _endpoints = [..._endpoints]..[index] = updated;
    await _persist();
    if (updated.id == _activeId) {
      ApiConfig.setRuntimeServerUrl(updated.url);
    }
    notifyListeners();
    if (updated.id == _activeId) {
      onActiveChanged?.call();
    }
  }

  /// Elimina un par. El activo no se puede eliminar (la app necesita
  /// siempre una ruta al servidor).
  Future<void> remove(String id) async {
    if (id == _activeId) {
      throw StateError('Activa otra ruta antes de eliminar esta.');
    }
    final before = _endpoints.length;
    _endpoints = _endpoints.where((e) => e.id != id).toList();
    if (_endpoints.length == before) return;
    await _persist();
    notifyListeners();
  }

  /// Activa un par: persiste la eleccion, aplica la URL al override
  /// de [ApiConfig] y notifica.
  Future<void> activate(String id) async {
    final endpoint = _endpoints.where((e) => e.id == id).firstOrNull;
    if (endpoint == null) {
      throw StateError('Esa ruta ya no existe en el directorio.');
    }
    if (_activeId == id) return;
    _activeId = id;
    await _persist();
    ApiConfig.setRuntimeServerUrl(endpoint.url);
    debugPrint('[Cauce] servidor activo: ${endpoint.name} -> ${endpoint.url}');
    notifyListeners();
    onActiveChanged?.call();
  }

  String _cleanName(String name) => name.trim();

  /// Secuencia local: junto con el timestamp garantiza ids unicos
  /// incluso cuando el reloj del dispositivo no avanza entre dos
  /// altas consecutivas.
  int _sequence = 0;

  String _newId() {
    final stamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    return 'srv-$stamp-${_sequence++}';
  }

  /// Persiste la lista y el activo. Un fallo de escritura no rompe
  /// el estado en memoria: queda en el log.
  Future<void> _persist() async {
    try {
      await _storage.write(
        _listKey,
        jsonEncode([for (final e in _endpoints) e.toJson()]),
      );
      if (_activeId != null) {
        await _storage.write(_activeKey, _activeId!);
      }
    } catch (e) {
      debugPrint('[Cauce] no se pudo persistir el directorio: $e');
    }
  }
}
