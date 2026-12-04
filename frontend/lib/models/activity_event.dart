/// Evento del registro de actividad de la sala.
///
/// `ActivityEvent` refleja el esquema `ActivityEventRead` del backend
/// (app/schemas/activity.py): un cambio relevante del estado de un
/// dispositivo (GET /api/activity), enriquecido por el servidor con
/// nombres de dispositivo y de medios para que la UI no haga consultas
/// extra por tarjeta.
library;

import 'package:flutter/material.dart';

/// Categoria de filtros de la pestana Actividad: los eventos de
/// pantallas cubren el estado operativo (encendida / en espera) y la
/// conectividad (conectado / desconectado); los de contenido, el
/// medio que la pantalla confirma reproducir.
enum ActivityCategory { screens, content }

class ActivityEvent {
  const ActivityEvent({
    required this.id,
    required this.eventType,
    required this.deviceUid,
    required this.deviceName,
    required this.createdAt,
    this.previousValue,
    this.newValue,
    this.previousMediaName,
    this.newMediaName,
    this.actor,
  });

  final int id;

  /// Tipo de evento del backend: 'device_state_changed',
  /// 'status_changed', 'media_changed'...
  final String eventType;

  final String deviceUid;
  final String deviceName;

  /// Valor anterior y nuevo como texto; su significado depende del
  /// tipo (active/idle, online/offline, ids de medios).
  final String? previousValue;
  final String? newValue;

  /// Nombres de medios resueltos por el servidor para los eventos
  /// media_changed; null si el medio salio de la biblioteca.
  final String? previousMediaName;
  final String? newMediaName;

  /// Usuario que causo el evento (asignacion de contenido confirmada
  /// por la pantalla); null en eventos originados por el dispositivo.
  final String? actor;

  final DateTime createdAt;

  factory ActivityEvent.fromJson(Map<String, dynamic> json) => ActivityEvent(
    id: json['id'] as int,
    eventType: json['event_type'] as String,
    deviceUid: json['device_uid'] as String,
    deviceName: json['device_name'] as String,
    previousValue: json['previous_value'] as String?,
    newValue: json['new_value'] as String?,
    previousMediaName: json['previous_media_name'] as String?,
    newMediaName: json['new_media_name'] as String?,
    actor: json['actor'] as String?,
    createdAt: DateTime.parse(json['created_at'] as String),
  );

  bool get isScreenStateChange => eventType == 'device_state_changed';
  bool get isStatusChange => eventType == 'status_changed';
  bool get isMediaChange => eventType == 'media_changed';

  /// Evento de pantallas: estado operativo o conectividad (el estado
  /// reportado por heartbeat es la fuente de la verdad: si deja de
  /// llegar, el dispositivo aparece como desconectado).
  bool get isScreenEvent => isScreenStateChange || isStatusChange;

  ActivityCategory get category =>
      isMediaChange ? ActivityCategory.content : ActivityCategory.screens;

  /// Titulo corto de la tarjeta.
  String get title {
    if (isScreenStateChange) {
      return newValue == 'idle' ? 'Pantalla en espera' : 'Pantalla encendida';
    }
    if (isStatusChange) {
      return newValue == 'online'
          ? 'Dispositivo conectado'
          : 'Dispositivo desconectado';
    }
    if (isMediaChange) return 'Contenido cambiado';
    return eventType;
  }

  /// Icono de la tarjeta segun el tipo y el valor nuevo.
  IconData get icon {
    if (isScreenStateChange) {
      return newValue == 'idle' ? Icons.tv_off_outlined : Icons.tv;
    }
    if (isStatusChange) {
      return newValue == 'online' ? Icons.link : Icons.link_off;
    }
    if (isMediaChange) return Icons.play_circle_outline;
    return Icons.event_note;
  }

  /// Nombre legible del medio actual; fallback al id crudo cuando el
  /// medio salio de la biblioteca, y null para 'unknown'.
  String? get currentMediaLabel {
    final name = newMediaName;
    if (name != null) return name;
    final value = newValue;
    if (value == null || value == 'unknown') return null;
    return value;
  }

  /// Nombre legible del medio anterior (mismo criterio).
  String? get previousMediaLabel {
    final name = previousMediaName;
    if (name != null) return name;
    final value = previousValue;
    if (value == null || value == 'unknown') return null;
    return value;
  }

  /// Tiempo transcurrido desde el evento, en formato corto.
  String relativeTime(DateTime now) {
    final elapsed = now.difference(createdAt);
    if (elapsed.isNegative) return 'hace instantes';
    final seconds = elapsed.inSeconds;
    if (seconds < 60) return 'hace $seconds s';
    final minutes = elapsed.inMinutes;
    if (minutes < 60) return 'hace $minutes min';
    final hours = elapsed.inHours;
    if (hours < 24) return 'hace $hours h';
    return 'hace ${elapsed.inDays} d';
  }
}
