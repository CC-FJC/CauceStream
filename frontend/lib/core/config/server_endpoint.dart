/// Par Nombre -> URL de un servidor Cauce.
///
/// La app puede encontrar el MISMO backend de la sala por varias
/// rutas: la IP de la red local (`http://10.15.1.150:8000`) o la IP
/// de Tailscale (`http://100.x.y.z:8000`) para operar desde fuera de
/// la red institucional. Cada par del directorio es una ruta, no
/// otro servidor: conmutar entre pares no invalida la sesion.
///
/// La normalizacion de direcciones es intencionalmente minima y sin
/// magia: se completa con `http://` cuando falta el esquema y se
/// limpian las barras finales; el resto lo escribe el usuario (host,
/// puerto, MagicDNS de Tailscale...). No se inventan puertos ni
/// rutas.
library;

class ServerEndpoint {
  const ServerEndpoint({
    required this.id,
    required this.name,
    required this.url,
  });

  /// Identificador estable del par dentro del almacenamiento local.
  final String id;

  /// Nombre visible (p. ej. "Local sala", "Tailscale").
  final String name;

  /// URL raiz del backend, ya normalizada: esquema incluido, sin
  /// barra final y siempre SIN el sufijo `/api`.
  final String url;

  Map<String, String> toJson() => {'id': id, 'name': name, 'url': url};

  factory ServerEndpoint.fromJson(Map<String, dynamic> json) {
    return ServerEndpoint(
      id: json['id'] as String,
      name: json['name'] as String,
      url: json['url'] as String,
    );
  }

  ServerEndpoint copyWith({String? name, String? url}) => ServerEndpoint(
    id: id,
    name: name ?? this.name,
    url: url ?? this.url,
  );

  /// Normaliza [raw] y devuelve la URL raiz, o null si no es valida:
  /// vacia, con espacios internos, sin host o con esquema distinto de
  /// http/https.
  ///
  /// Acepta tanto `10.15.1.150:8000` como
  /// `http://10.15.1.150:8000/`: sin esquema se sobreentiende http
  /// (la red de la sala no usa TLS) y la barra final se elimina.
  /// Las direcciones no contienen espacios: la regla evita que
  /// frases sueltas (que Uri acepta por flexibilidad) pasen por
  /// validas.
  static String? tryNormalizeUrl(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return null;
    if (text != text.replaceAll(RegExp(r'\s'), '')) return null;
    if (!text.contains('://')) text = 'http://$text';
    while (text.endsWith('/')) {
      text = text.substring(0, text.length - 1);
    }
    final uri = Uri.tryParse(text);
    if (uri == null || uri.host.isEmpty) return null;
    if (uri.scheme != 'http' && uri.scheme != 'https') return null;
    return text;
  }

  /// Version estricta de [tryNormalizeUrl] para el dominio: lanza
  /// [FormatException] cuando la direccion no es valida.
  static String normalizeUrl(String raw) {
    final normalized = tryNormalizeUrl(raw);
    if (normalized == null) {
      throw const FormatException('La direccion del servidor no es valida.');
    }
    return normalized;
  }

  /// Mensaje de error de la direccion para la UI, o null cuando es
  /// valida: evita try/catch en los formularios.
  static String? urlError(String raw) {
    if (raw.trim().isEmpty) return 'Ingresa la direccion del servidor.';
    if (tryNormalizeUrl(raw) != null) return null;
    return 'La direccion no es valida (p. ej. 10.15.1.150:8000).';
  }

  /// Mensaje de error del nombre para la UI, o null cuando es valido.
  static String? nameError(String name) {
    if (name.trim().isEmpty) return 'Ingresa un nombre para el servidor.';
    return null;
  }
}
