/// Comprobacion de conectividad con el servidor Cauce.
///
/// Una unica peticion HTTP al endpoint de salud del backend
/// (`GET /api/health`, respuesta `{"status": "ok"}`): la API
/// respondiendo es la prueba real de que el servidor esta vivo.
/// Nunca se usa ping ICMP: no garantiza que la API este operativa
/// y el firewall puede bloquearlo. Toda la configuracion (URL
/// activa y timeout) vive en [ApiConfig].
///
/// El resultado distingue tres estados: la API responde
/// ([ServerHealth.active]), el host respondio pero no sirve la API
/// ([ServerHealth.off], puerto cerrado o contrato roto) y nadie
/// respondio ([ServerHealth.unreachable], sin ruta, DNS, timeout —
/// p. ej. LAN de la sala sondeada desde otra red o desde un tunel
/// VPN sin salida).
///
/// El destino se resuelve en cada sonda: cuando el directorio de
/// servidores activa otra ruta (LAN/Tailscale), el indicador la usa
/// en el siguiente sondeo sin recrear el servicio.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/config/api_config.dart';

/// Resultado de una comprobacion de salud del servidor Cauce.
enum ServerHealth {
  /// El backend respondio HTTP 200 con el contrato (`status: ok`).
  active,

  /// Hubo una RESPUESTA TCP desde la maquina destino — el puerto esta
  /// cerrado (connection refused), la conexion se corto (reset) o
  /// respondio algo que no cumple el contrato de salud—: la maquina
  /// esta viva y en la red, pero la API no esta sirviendo.
  off,

  /// NADIE respondio: sin ruta hacia la red (ENETUNREACH,
  /// EHOSTUNREACH), DNS caido, timeout silencioso (VPN sin salida al
  /// destino, firewall que descarta) o un error de red sin
  /// clasificar. Es lo mas prudente que puede afirmarse: no hubo
  /// camino verificable hasta un servicio que escuche. Cubre el caso
  /// "estoy en otra red" (p. ej. Tailscale con datos moviles
  /// sondeando la IP de la LAN de la sala).
  unreachable,
}

class ConnectivityService {
  ConnectivityService({
    http.Client? client,
    String? serverUrl,
    Duration? timeout,
  }) : _client = client ?? http.Client(),
       timeout = timeout ?? ApiConfig.connectivityTimeout,
       serverUrl = _cleanServerUrl(serverUrl);

  final http.Client _client;

  /// Servidor explicito para este sondeo (pruebas o sondas fijas).
  /// Null: cada sonda usa la URL ACTIVA de [ApiConfig], de modo que
  /// el indicador sigue los cambios de servidor en runtime sin
  /// recrear el servicio.
  final String? serverUrl;

  /// Espera maxima por comprobacion.
  final Duration timeout;

  /// Endpoint de salud contra el que se comprueba el servidor
  /// vigente.
  String get healthUrl =>
      '${serverUrl ?? ApiConfig.activeServerUrl}/api${ApiConfig.healthPath}';

  /// Sonda el endpoint de salud y clasifica el resultado en
  /// [ServerHealth]. Nunca lanza: cualquier fallo se traduce a un
  /// estado. Si el primer intento no da [ServerHealth.active] se
  /// reintenta una sola vez antes de declarar el fallo: en redes de
  /// sala con perdida de paquetes, un sondeo perdido o lento no debe
  /// voltear la pastilla a "Apagado"/"Inaccesible" por si solo. Con
  /// dos intentos el peor caso son 2x[timeout] (10s por defecto,
  /// dentro del intervalo de sondeo de 15s).
  Future<ServerHealth> check() async {
    final first = await _probe();
    if (first == ServerHealth.active) return first;
    return _probe();
  }

  Future<ServerHealth> _probe() async {
    try {
      final response = await _client.get(Uri.parse(healthUrl)).timeout(timeout);
      if (response.statusCode != 200) {
        // Algo respondio en el puerto pero no es la API de Cauce.
        debugPrint(
          '[Cauce] health $healthUrl respondio HTTP ${response.statusCode}',
        );
        return ServerHealth.off;
      }
      final dynamic body;
      try {
        body = jsonDecode(response.body);
      } catch (_) {
        debugPrint('[Cauce] health $healthUrl body no-JSON: ${response.body}');
        return ServerHealth.off;
      }
      if (body is Map && body['status'] == 'ok') {
        return ServerHealth.active;
      }
      debugPrint(
        '[Cauce] health $healthUrl contrato incumplido: ${response.body}',
      );
      return ServerHealth.off;
    } on TimeoutException {
      // Nadie respondio dentro de la espera: tanto puede ser una
      // maquina apagada en la LAN como un tunel VPN (Tailscale)
      // descartando paquetes hacia una red a la que no pertenece el
      // dispositivo. La pastilla no tiene forma de distinguirlo:
      // reporta red inaccesible, nunca un "apagado" que no se vio.
      debugPrint(
        '[Cauce] health $healthUrl timeout tras $timeout sin respuesta',
      );
      return ServerHealth.unreachable;
    } on SocketException catch (e) {
      // El motivo del fallo queda en el log (adb logcat / flutter
      // logs) junto con la clasificacion elegida.
      final health = _classifySocket(e);
      debugPrint('[Cauce] health $healthUrl fallo de red [$health]: $e');
      return health;
    } catch (e) {
      // HandshakeException y otros: se llego a algo que no es la API
      // de Cauce -> el servidor de sala esta caido.
      debugPrint('[Cauce] health $healthUrl fallo inesperado: $e');
      return ServerHealth.off;
    }
  }

  /// Normaliza el servidor explicito del constructor: null/vacio
  /// significan "seguir la URL activa de [ApiConfig]".
  static String? _cleanServerUrl(String? url) {
    final clean = url?.trim() ?? '';
    return clean.isEmpty ? null : clean;
  }

  /// Clasifica un [SocketException] entre "hubo respuesta del host"
  /// ([ServerHealth.off]) y "nadie respondio"
  /// ([ServerHealth.unreachable]) usando el codigo del SO y, como
  /// respaldo, el mensaje (los codigos varian entre Android, Linux y
  /// Windows). Prudente por defecto: lo que no respondio no puede
  /// reportarse como servidor apagado.
  static ServerHealth _classifySocket(SocketException e) {
    final code = e.osError?.errorCode;
    final message = '${e.message} ${e.osError?.message}'.toLowerCase();
    switch (code) {
      // El host RESPONDIO: puerto cerrado o conexion interrumpida
      // (la maquina esta viva), o la pila de red sabe que el host
      // esta abajo (nivel de enlace: se llego hasta su segmento).
      case 111: // ECONNREFUSED
      case 10061: // WSAECONNREFUSED
      case 104: // ECONNRESET
      case 10054: // WSAECONNRESET
      case 112: // EHOSTDOWN
      case 10064: // WSAEHOSTDOWN
        return ServerHealth.off;
      // Nadie respondio ni hay ruta: la LAN de la sala desde otra
      // red, un tunel VPN sin salida al destino, DNS caido...
      case 110: // ETIMEDOUT
      case 10060: // WSAETIMEDOUT
      case 101: // ENETUNREACH
      case 10051: // WSAENETUNREACH
      case 113: // EHOSTUNREACH
      case 10065: // WSAEHOSTUNREACH
      case -2: // EAI_NONAME (DNS)
      case 8: // EAI_AGAIN (DNS temporal)
      case 11001: // WSAHOST_NOT_FOUND
        return ServerHealth.unreachable;
    }
    if (message.contains('refused') ||
        message.contains('reset') ||
        message.contains('host is down')) {
      return ServerHealth.off;
    }
    if (message.contains('unreachable') ||
        message.contains('no route') ||
        message.contains('timed out') ||
        message.contains('timeout') ||
        message.contains('host lookup') ||
        message.contains('no such host') ||
        message.contains('name or service not known')) {
      return ServerHealth.unreachable;
    }
    // Codigo desconocido: nadie confirmo un camino hasta el
    // servidor. No se afirma que este apagado.
    return ServerHealth.unreachable;
  }
}
