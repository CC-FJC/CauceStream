/// Cliente HTTP central para la API de Cauce.
///
/// Toda peticion pasa por aqui: se inyecta el token de sesion como
/// `Authorization: Bearer`, se interpreta el formato de errores del
/// backend ({code, detail}) y se clasifica cada fallo en
/// [ApiException]. Nunca se registran tokens ni credenciales en logs.
///
/// Ademas del JSON habitual, cubre las subidas multipart de la
/// biblioteca de medios y las descargas binarias autenticadas (p. ej.
/// la vista previa de una imagen).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'api_exception.dart';

class ApiClient {
  ApiClient({http.Client? client, required this.baseUrl})
    : _client = client ?? http.Client();

  final http.Client _client;

  /// URL base de la API (p. ej. `http://10.15.1.150:8800/api`).
  /// Mutable en runtime: al ser compartido por todos los services,
  /// redirigirlo cambia el destino de todas las peticiones
  /// siguientes (main() lo hace cuando el directorio de servidores
  /// activa otro par).
  String baseUrl;

  /// Redirige la base de la API (cambio de servidor en runtime).
  /// Ignora cadenas vacias y asignaciones redundantes.
  void setBaseUrl(String next) {
    final clean = next.trim();
    if (clean.isEmpty || clean == baseUrl) return;
    baseUrl = clean;
  }
  String? accessToken;

  Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    'Accept': 'application/json',
    if (accessToken != null && accessToken!.isNotEmpty)
      'Authorization': 'Bearer $accessToken',
  };

  /// Tiempo de espera por defecto para las peticiones. El backend corre
  /// en el hardware de la sala (Docker sobre el nodo central), donde las
  /// operaciones con bcrypt o con el arranque en frio pueden tardar
  /// varios segundos; por eso el margen es generoso.
  static const Duration defaultTimeout = Duration(seconds: 20);

  /// Margen para subidas multipart: los archivos de medios viajan
  /// completos por la LAN (limite del servidor: 200 MB) y un envio
  /// grande tarda mas que una peticion JSON normal.
  static const Duration uploadTimeout = Duration(seconds: 120);

  /// Timeout de subida escalado por tamano: el piso de [uploadTimeout]
  /// mas un margen a tasa lenta (512 KB/s garantizados). Un video de
  /// 200 MB sobre Wi-Fi congestionado (~1.5 MB/s -> ~135 s) no debe
  /// abortar con un error enganoso de "servidor sin respuesta".
  static Duration uploadTimeoutFor(int contentBytes) {
    final slowSeconds = (contentBytes / (512 * 1024)).ceil();
    return uploadTimeout + Duration(seconds: slowSeconds);
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    final cleanBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final cleanPath = path.startsWith('/') ? path : '/$path';
    return Uri.parse(
      '$cleanBase$cleanPath',
    ).replace(queryParameters: query == null || query.isEmpty ? null : query);
  }

  /// Ejecuta una peticion y devuelve el cuerpo JSON decodificado
  /// (o null cuando la respuesta viene vacia, p. ej. 204).
  ///
  /// [timeout] permite alargar la espera para operaciones costosas
  /// (p. ej. el login, que ejecuta bcrypt en el servidor).
  Future<dynamic> send(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? query,
    Duration? timeout,
  }) async {
    final uri = _uri(path, query);
    http.Response response;
    try {
      final request = http.Request(method, uri)..headers.addAll(_headers);
      if (body != null) {
        request.body = jsonEncode(body);
      }
      response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(timeout ?? defaultTimeout);
    } on TimeoutException {
      throw ApiException(
        kind: ApiErrorKind.network,
        message: 'El servidor Cauce no responde (tiempo de espera agotado).',
      );
    } catch (_) {
      throw ApiException(
        kind: ApiErrorKind.network,
        message:
            'No hay conexion con el servidor Cauce. Verifica la red de la sala.',
      );
    }

    return _decode(response);
  }

  Future<dynamic> get(
    String path, {
    Map<String, String>? query,
    Duration? timeout,
  }) => send('GET', path, query: query, timeout: timeout);

  Future<dynamic> post(
    String path, {
    Map<String, dynamic>? body,
    Duration? timeout,
  }) => send('POST', path, body: body, timeout: timeout);

  Future<dynamic> put(String path, {Map<String, dynamic>? body}) =>
      send('PUT', path, body: body);

  Future<dynamic> patch(String path, {Map<String, dynamic>? body}) =>
      send('PATCH', path, body: body);

  Future<dynamic> delete(String path) => send('DELETE', path);

  /// Subida multipart (archivos de la biblioteca de medios).
  ///
  /// Adjunta el token, envia los campos de formulario y el archivo, y
  /// clasifica la respuesta con el mismo [_decode] que el resto de
  /// peticiones. El Content-Type lo fija MultipartRequest (boundary):
  /// nunca se declara a mano.
  ///
  /// [onProgress] recibe (bytes enviados, total) mientras el cuerpo
  /// viaja por la LAN: la UI de subida lo usa para su barra de
  /// progreso.
  ///
  /// [sendWith] permite enviar con un cliente http DEDICADO (por
  /// subida) en lugar del compartido de la app: asi cancelar cierra
  /// solo ese socket sin cortar el resto del trafico. El llamador es
  /// dueno de su ciclo de vida (cerrarlo aborta el envio en curso).
  Future<dynamic> postMultipart(
    String path, {
    Map<String, String> fields = const {},
    List<http.MultipartFile> files = const [],
    Duration? timeout,
    void Function(int sent, int total)? onProgress,
    http.Client? sendWith,
  }) async {
    final uri = _uri(path);
    http.Response response;
    try {
      final request = _CountingMultipartRequest('POST', uri, onProgress)
        ..headers['Accept'] = 'application/json'
        ..fields.addAll(fields)
        ..files.addAll(files);
      final token = accessToken;
      if (token != null && token.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer $token';
      }
      response = await (sendWith ?? _client)
          .send(request)
          .then(http.Response.fromStream)
          .timeout(timeout ?? uploadTimeout);
    } on TimeoutException {
      throw ApiException(
        kind: ApiErrorKind.network,
        message:
            'La subida tardó demasiado y se cancelo (servidor sin respuesta).',
      );
    } catch (_) {
      throw ApiException(
        kind: ApiErrorKind.network,
        message:
            'No hay conexion con el servidor Cauce. Verifica la red de la sala.',
      );
    }
    return _decode(response);
  }

  /// Descarga binaria autenticada (p. ej. el archivo de un medio para
  /// su vista previa). Devuelve los bytes; los fallos se clasifican
  /// con [_decode].
  Future<Uint8List> getBytes(String path, {Duration? timeout}) async {
    final uri = _uri(path);
    http.Response response;
    try {
      final request = http.Request('GET', uri)..headers.addAll(_headers);
      response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(timeout ?? defaultTimeout);
    } on TimeoutException {
      throw ApiException(
        kind: ApiErrorKind.network,
        message: 'El servidor Cauce no responde (tiempo de espera agotado).',
      );
    } catch (_) {
      throw ApiException(
        kind: ApiErrorKind.network,
        message:
            'No hay conexion con el servidor Cauce. Verifica la red de la sala.',
      );
    }
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return response.bodyBytes;
    }
    _decode(response);
    throw StateError('unreachable: _decode siempre lanza en error');
  }

  dynamic _decode(http.Response response) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final raw = response.body;
      if (raw.isEmpty) return null;
      return jsonDecode(raw);
    }

    String detail = 'Error inesperado del servidor.';
    String? code;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        final rawDetail = decoded['detail'];
        if (rawDetail is String) {
          detail = rawDetail;
        } else if (rawDetail is Map<String, dynamic>) {
          // Detalle estructurado del backend (p. ej. el 409 del
          // pairing Samsung devuelve {kind, detail}): mensaje legible
          // y causa por maquina por separado.
          final nested = rawDetail['detail'] as String?;
          detail = (nested == null || nested.isEmpty)
              ? rawDetail.toString()
              : nested;
          code = rawDetail['kind'] as String? ?? code;
        }
        code = decoded['code'] as String? ?? code;
      }
    } catch (_) {
      // El cuerpo no es JSON: se conserva el mensaje generico.
    }

    if (response.statusCode == 401 || response.statusCode == 403) {
      throw ApiException(
        kind: ApiErrorKind.auth,
        message: detail,
        statusCode: response.statusCode,
        code: code,
      );
    }
    if (response.statusCode == 413) {
      // Tamano de subida: usa el detail del backend y, si viene sin
      // cuerpo util, un mensaje claro de tamano.
      final generic = detail == 'Error inesperado del servidor.';
      throw ApiException(
        kind: ApiErrorKind.client,
        message: generic
            ? 'El archivo supera el tamano maximo permitido por el servidor.'
            : detail,
        statusCode: 413,
        code: code ?? 'payload_too_large',
      );
    }
    if (response.statusCode >= 500) {
      throw ApiException(
        kind: ApiErrorKind.server,
        message: detail,
        statusCode: response.statusCode,
        code: code,
      );
    }
    throw ApiException(
      kind: ApiErrorKind.client,
      message: detail,
      statusCode: response.statusCode,
      code: code,
    );
  }
}

/// MultipartRequest que reporta el avance del envio: envuelve el
/// stream del cuerpo con un contador de bytes. No altera el cuerpo.
class _CountingMultipartRequest extends http.MultipartRequest {
  _CountingMultipartRequest(super.method, super.url, this.onProgress);

  final void Function(int sent, int total)? onProgress;

  @override
  http.ByteStream finalize() {
    final stream = super.finalize();
    final callback = onProgress;
    if (callback == null) return stream;
    final total = contentLength;
    var sent = 0;
    return http.ByteStream(
      stream.map((chunk) {
        sent += chunk.length;
        callback(sent, total);
        return chunk;
      }),
    );
  }
}
