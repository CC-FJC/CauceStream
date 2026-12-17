/// Configuracion central del acceso al servidor Cauce.
///
/// Un unico lugar decide a que direccion se conecta la app: la URL
/// local del servidor de la sala o, cuando la sala la configure, la
/// URL de Tailscale. Ninguna direccion se escribe suelta por el
/// codigo; todo deriva de aqui.
///
/// Ademas de los defaults de compilacion existe un override de
/// runtime mantenido por el directorio de servidores
/// ([ServerEndpoint] + ServerDirectory): el usuario registra pares
/// Nombre -> IP desde la pastilla del login y activa el que quiera
/// sin recompilar. El override siempre gana a los dart-define, y los
/// defaults de compilacion siembran el directorio en el primer
/// arranque ('Local sala' + 'Tailscale').
///
/// Sobrescribible en tiempo de compilacion con:
///   flutter run --dart-define=CAUCE_SERVER_LOCAL_URL=http://10.15.1.150:8800
///   flutter run --dart-define=CAUCE_SERVER_TAILSCALE_URL=http://100.x.y.z:8800
library;

import 'dart:core';

class ApiConfig {
  const ApiConfig._();

  /// URL del servidor local de la sala (raiz del backend, sin /api).
  /// Puerto 8800: el de produccion nativa del servidor (ver
  /// backend/docs/server_startup.md).
  static const String serverLocalUrl = String.fromEnvironment(
    'CAUCE_SERVER_LOCAL_URL',
    defaultValue: 'http://10.15.1.150:8800',
  );

  /// URL del servidor por Tailscale de la sala: SEMILLA del par
  /// 'Tailscale' del directorio de servidores. Las instalaciones
  /// frescas (mediadores, admins) nacen con ella ya configurada y
  /// editable desde el modal; si la IP cambia basta editar el par en
  /// cada dispositivo o recompilar con:
  ///   flutter run --dart-define=CAUCE_SERVER_TAILSCALE_URL=http://100.x.y.z:8800
  static const String serverTailscaleUrl = String.fromEnvironment(
    'CAUCE_SERVER_TAILSCALE_URL',
    defaultValue: 'http://100.126.206.87:8800',
  );

  // --- Conmutacion de servidor en runtime ---

  /// Override de runtime elegido desde el directorio de servidores,
  /// persistido solo en el dispositivo. Null mientras no exista; en
  /// su ausencia mandan los defaults de compilacion. Solo
  /// ServerDirectory escribe este valor.
  static String? _runtimeServerOverride;

  /// URL del servidor elegida en runtime (null si no hay override).
  static String? get runtimeServerOverride => _runtimeServerOverride;

  /// Fija (o limpia con null/vacio) el override de runtime. Lo
  /// escribe ServerDirectory al cargar el directorio y al activar o
  /// editar el par activo.
  static void setRuntimeServerUrl(String? url) {
    final clean = url?.trim() ?? '';
    _runtimeServerOverride = clean.isEmpty ? null : clean;
  }

  /// Direccion activa del servidor: primero el override de runtime
  /// (par activo del directorio); si no existe (sin directorio:
  /// tests, previews), la direccion local de compilacion. La ruta
  /// Tailscale NUNCA se activa sola: es una opcion mas del
  /// directorio, no un fallback automatico.
  static String get activeServerUrl {
    final override = _runtimeServerOverride;
    if (override != null && override.isNotEmpty) return override;
    return serverLocalUrl;
  }

  /// URL base de la API: siempre deriva de la direccion activa.
  static String get apiBaseUrl => '$activeServerUrl/api';

  /// Prefijo de red de la sala, informativo.
  static const String lanSubnet = '10.15.0.0/16';

  // --- Sondeo de conectividad (indicador LAN) ---

  static const int _connectivityCheckIntervalSeconds = int.fromEnvironment(
    'CAUCE_CONNECTIVITY_CHECK_INTERVAL',
    defaultValue: 15,
  );

  static const int _connectivityTimeoutSeconds = int.fromEnvironment(
    'CAUCE_CONNECTIVITY_TIMEOUT',
    defaultValue: 5,
  );

  /// Intervalo entre comprobaciones de conectividad con el servidor.
  static Duration get connectivityCheckInterval =>
      Duration(seconds: _connectivityCheckIntervalSeconds);

  /// Espera maxima por comprobacion de salud: una peticion colgada
  /// nunca deja el indicador en comprobacion indefinida.
  static Duration get connectivityTimeout =>
      Duration(seconds: _connectivityTimeoutSeconds);

  // --- Rutas de la API ---

  static const String healthPath = '/health';
  static const String loginPath = '/auth/login';
  static const String usersPath = '/users';
  static const String rolesPath = '/roles';
  static const String permissionsPath = '/permissions';
  static const String devicesPath = '/devices';
  static const String assignmentsPath = '/assignments';
  static const String mediaPath = '/media';

  /// Registro de actividad de la sala: eventos relevantes de los
  /// dispositivos (estado de pantalla, conectividad, contenido).
  static const String activityPath = '/activity';

  /// Endpoint TEMPORAL de encendido/apagado maestro de la sala
  /// (/room/power). Ver backend/docs/room_power_temporal.md: se
  /// reemplazara por el control maestro individualizado.
  static const String roomPowerPath = '/room';

  /// Programacion de encendido/apagado de la sala (/room/schedule):
  /// la fila unica de horario y dias que el servidor dispara solo
  /// (permisos schedules.view / schedules.manage). Ver
  /// backend/docs/schedules.md.
  static const String roomSchedulePath = '/room/schedule';
}
