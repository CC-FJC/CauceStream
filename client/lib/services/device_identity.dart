import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Resuelve el device_uid del equipo: la identidad con la que el
/// servidor lo registra (heartbeats, WS, asignaciones). NO es el
/// nombre visible:
///
/// - Android: el canal nativo `getDeviceUid` devuelve el nombre
///   configurado si existe y difiere del modelo de fabrica (tablets
///   ya nombradas conservan su registro); si falta (Quest, TV boxes),
///   `Build.MODEL` + sufijo de 6 hex de ANDROID_ID: unico por equipo
///   y estable (sobrevive a reinstalaciones de la app; cambia solo
///   con reset de fabrica o cambio de perfil de usuario).
/// - Windows: COMPUTERNAME (u hostname). Renombrar el equipo cambia
///   la identidad (re-registrar en el servidor).
/// - Linux: hostname. Igual que Windows.
///
/// El nombre bonito lo pone el operador en el registro del servidor:
/// renombrar ahi NO toca la identidad.
class DeviceIdentity {
  DeviceIdentity._();

  static const MethodChannel _channel = MethodChannel('cauce_stream/device');

  /// Límite que exige el backend en `device_uid`.
  static const int maxDeviceUidLength = 100;

  static Future<String> resolve() async {
    final name = await _rawName();
    return truncate(name);
  }

  /// Recorta al límite del backend (la identidad no puede crecer al
  /// infinito con nombres largos de OEM).
  @visibleForTesting
  static String truncate(String name) {
    if (name.length <= maxDeviceUidLength) return name;
    debugPrint(
      '[CAUCE] Nombre de dispositivo demasiado largo (${name.length} > '
      '$maxDeviceUidLength); se trunca: "$name"',
    );
    return name.substring(0, maxDeviceUidLength);
  }

  static Future<String> _rawName() async {
    if (Platform.isWindows) {
      final envName = Platform.environment['COMPUTERNAME'];
      final name = (envName != null && envName.trim().isNotEmpty)
          ? envName
          : Platform.localHostname;
      return name.trim();
    }
    if (Platform.isAndroid) {
      return androidUid(_channel);
    }
    return Platform.localHostname.trim();
  }

  /// Camino Android, aislado para pruebas con el canal simulado.
  ///
  /// `getDeviceUid` es la identidad real (nombre propio o
  /// modelo+sufijo). Fallback a `getDeviceName` si el canal viene de
  /// un nativo viejo, y vacio (heartbeat deshabilitado desde main) si
  /// el canal no esta disponible.
  @visibleForTesting
  static Future<String> androidUid(MethodChannel channel) async {
    try {
      final uid = await channel.invokeMethod<String>('getDeviceUid');
      if (uid != null && uid.trim().isNotEmpty) return uid.trim();
    } on PlatformException catch (e) {
      debugPrint('[CAUCE] No se pudo leer la identidad Android: ${e.message}');
    } on MissingPluginException {
      // Metodo no implementado por un nativo viejo: fallback.
    }
    try {
      final name = await channel.invokeMethod<String>('getDeviceName');
      if (name != null && name.trim().isNotEmpty) return name.trim();
    } on PlatformException catch (e) {
      debugPrint('[CAUCE] No se pudo leer el nombre Android: ${e.message}');
    } on MissingPluginException {
      // Canal no disponible (p. ej. en tests): se devuelve vacío y el
      // heartbeat queda deshabilitado desde main.
    }
    return '';
  }

  /// MAC de la interfaz de red activa, en formato AA:BB:CC:DD:EE:FF.
  ///
  /// La usa el servidor para Wake-on-LAN (app/power del backend).
  /// En Android se lee del canal nativo: WifiManager devuelve
  /// 02:00:00:00:00:00 desde Android 6 por privacidad, así que ahí se
  /// lee de NetworkInterface. En otras plataformas se deriva de
  /// NetworkInterface directamente. null si no se puede determinar.
  static Future<String?> resolveMacAddress() async {
    if (Platform.isAndroid) {
      try {
        final mac = await _channel.invokeMethod<String>('getMacAddress');
        if (mac != null && isValidMac(mac)) return mac.toUpperCase();
      } on PlatformException catch (e) {
        debugPrint('[CAUCE] No se pudo leer la MAC Android: ${e.message}');
      } on MissingPluginException {
        // Canal no disponible (p. ej. en tests).
      }
      return null;
    }
    // dart:io no expone la MAC en otras plataformas: solo Android la
    // reporta (vía canal nativo). En el resto se registra a mano en el
    // servidor o se omite (sin Wake-on-LAN).
    return null;
  }

  static bool isValidMac(String mac) =>
      RegExp(r'^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$').hasMatch(mac);

  /// Pantalla encendida (`PowerManager.isInteractive` en Android;
  /// estado del monitor por GUID_CONSOLE_DISPLAY_STATE en Windows),
  /// según el canal nativo.
  ///
  /// Es la fuente del `device_state` real del heartbeat: con una web
  /// externa (Custom Tab) encima la app está pausada, pero la pantalla
  /// — y la experiencia — siguen activas; en espera es pantalla
  /// apagada. null en plataformas sin el canal (macOS/Linux, tests):
  /// el heartbeat cae al ciclo de vida.
  static Future<bool?> resolveIsInteractive() async {
    if (!Platform.isAndroid && !Platform.isWindows) return null;
    try {
      return await _channel.invokeMethod<bool>('isInteractive') == true;
    } on PlatformException catch (e) {
      debugPrint('[CAUCE] No se pudo leer el estado de pantalla: ${e.message}');
      return null;
    } on MissingPluginException {
      // Canal no disponible (p. ej. en tests): fallback al ciclo de vida.
      return null;
    }
  }

  /// ¿Corre el cliente en una TV (UI leanback: Google TV / Android TV)?
  ///
  /// Decide el modo de navegación de medios sin táctil (p. ej. el PDF
  /// pasa páginas con el D-pad en vez de scroll continuo). null en
  /// plataformas sin el canal (desktop, tests): el reproductor usa el
  /// modo táctil por defecto.
  static Future<bool?> resolveIsTelevision() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<bool>('isTelevision') == true;
    } on PlatformException catch (e) {
      debugPrint('[CAUCE] No se pudo leer el modo de UI: ${e.message}');
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
