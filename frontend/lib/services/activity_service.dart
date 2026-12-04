/// Servicio del registro de actividad contra el backend Cauce.
///
/// Contrato real:
/// - GET /api/activity            (permiso `devices.view`)
///
/// El backend devuelve una pagina (`total` + `events`) en orden
/// cronologico inverso; los eventos vienen enriquecidos (nombre del
/// dispositivo, nombres de medios, actor), asi que una pagina se
/// renderiza sin consultas adicionales.
library;

import '../core/config/api_config.dart';
import '../core/network/api_client.dart';
import '../models/activity_event.dart';

/// Una pagina del registro: los eventos y el total que coincide con
/// los mismos filtros (la UI pagina con "cargar mas").
class ActivityPage {
  const ActivityPage({required this.total, required this.events});

  final int total;
  final List<ActivityEvent> events;

  factory ActivityPage.fromJson(Map<String, dynamic> json) => ActivityPage(
    total: json['total'] as int,
    events: [
      for (final item in (json['events'] as List<dynamic>))
        ActivityEvent.fromJson(item as Map<String, dynamic>),
    ],
  );
}

class ActivityService {
  ActivityService({required ApiClient client}) : _client = client;

  final ApiClient _client;

  /// Consulta el registro con filtros y paginacion.
  ///
  /// [eventTypes]: tipos de evento del backend (device_state_changed,
  /// status_changed, media_changed); vacio = el conjunto por defecto
  /// del modulo. [since]/[until] acotan el rango temporal (se envian
  /// en UTC ISO 8601). [limit]/[offset] paginan; `total` en la
  /// respuesta cuenta todos los eventos que coinciden, no solo la
  /// pagina.
  Future<ActivityPage> getActivity({
    List<String> eventTypes = const [],
    String? deviceUid,
    DateTime? since,
    DateTime? until,
    int limit = 30,
    int offset = 0,
  }) async {
    final data = await _client.get(
      ApiConfig.activityPath,
      query: {
        'limit': '$limit',
        'offset': '$offset',
        if (eventTypes.isNotEmpty) 'event_types': eventTypes.join(','),
        if (deviceUid != null && deviceUid.isNotEmpty)
          'device_uid': deviceUid,
        if (since != null) 'since': since.toUtc().toIso8601String(),
        if (until != null) 'until': until.toUtc().toIso8601String(),
      },
    );
    // Respuestas con otra forma (p. ej. un backend antiguo) se
    // reportan como error de formato, no como fallo del cliente.
    if (data is! Map<String, dynamic>) {
      throw const FormatException(
        'Respuesta inesperada del registro de actividad.',
      );
    }
    return ActivityPage.fromJson(data);
  }
}
