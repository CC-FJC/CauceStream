/// Controlador del registro de actividad de la sala: unica fuente de
/// verdad de la pestana Actividad.
///
/// Mantiene los filtros (categoria, dispositivo, rango de fecha), la
/// pagina cargada y el total que coincide con esos filtros. La
/// paginacion es real ("cargar mas" pide la pagina siguiente al
/// servidor); los errores nunca lanzan: se exponen en [errorMessage]
/// conservando la ultima lista conocida, igual que el resto de los
/// controladores de la app.
library;

import 'package:flutter/foundation.dart';

import '../core/network/api_exception.dart';
import '../models/activity_event.dart';
import '../services/activity_service.dart';

/// Categoria del filtro de la pestana. `all` usa el conjunto por
/// defecto del backend (pantallas + contenido).
enum ActivityFilter { all, screens, content }

/// Rango temporal del filtro.
enum ActivityDateRange { today, week, month, all }

enum ActivityLoadStatus { idle, loading, ready, error }

class ActivityController extends ChangeNotifier {
  ActivityController({
    required ActivityService service,
    DateTime Function()? now,
  }) : _service = service,
       _now = now ?? DateTime.now;

  final ActivityService _service;

  /// Reloj inyectable: en pruebas permite fijar el rango de fecha de
  /// forma determinista sin esperar el tiempo real.
  final DateTime Function() _now;

  /// Tamano de pagina del registro. El backend limita cada consulta a
  /// 100 eventos; 30 mantiene las tarjetas fluidas.
  static const int pageSize = 30;

  ActivityFilter _filter = ActivityFilter.all;
  ActivityFilter get filter => _filter;

  ActivityDateRange _dateRange = ActivityDateRange.all;
  ActivityDateRange get dateRange => _dateRange;

  String? _deviceUid;
  String? get deviceUid => _deviceUid;

  List<ActivityEvent> _events = const [];
  List<ActivityEvent> get events => _events;

  /// Total de eventos que coinciden con los filtros actuales (no solo
  /// los cargados): la UI decide si queda una pagina siguiente.
  int _total = 0;
  int get total => _total;

  /// true cuando quedan eventos por cargar.
  bool get hasMore => _events.length < _total;

  ActivityLoadStatus _status = ActivityLoadStatus.idle;
  ActivityLoadStatus get status => _status;

  String? _errorMessage;
  String? get errorMessage => _errorMessage;

  /// Momento del ultimo sondeo exitoso; null si nunca ha habido datos.
  DateTime? get fetchedAt => _fetchedAt;
  DateTime? _fetchedAt;

  bool _fetching = false;

  /// true mientras hay una consulta en vuelo (refresh o cargar mas).
  bool get isRefreshing => _fetching;

  /// Momento del ultimo evento cargado, para la cabecera de la
  /// seccion; null con el registro vacio.
  DateTime? get latestEventAt =>
      _events.isEmpty ? null : _events.first.createdAt;

  /// Tipos de evento del backend segun la categoria elegida. Vacio =
  /// conjunto por defecto del modulo (pantallas + contenido).
  List<String> get _eventTypes {
    switch (_filter) {
      case ActivityFilter.screens:
        return const ['device_state_changed', 'status_changed'];
      case ActivityFilter.content:
        return const ['media_changed'];
      case ActivityFilter.all:
        return const [];
    }
  }

  /// Inicio del rango temporal segun el filtro elegido; null = todo
  /// el historial disponible.
  DateTime? get _since {
    final now = _now();
    switch (_dateRange) {
      case ActivityDateRange.today:
        return DateTime(now.year, now.month, now.day);
      case ActivityDateRange.week:
        return now.subtract(const Duration(days: 7));
      case ActivityDateRange.month:
        return now.subtract(const Duration(days: 30));
      case ActivityDateRange.all:
        return null;
    }
  }

  /// Cambia la categoria y recarga desde la primera pagina.
  set filter(ActivityFilter value) {
    if (_filter == value) return;
    _filter = value;
    refresh();
  }

  /// Cambia el rango temporal y recarga desde la primera pagina.
  set dateRange(ActivityDateRange value) {
    if (_dateRange == value) return;
    _dateRange = value;
    refresh();
  }

  /// Filtra por un dispositivo del inventario; null = todos. Recarga
  /// desde la primera pagina.
  set deviceUid(String? value) {
    if (_deviceUid == value) return;
    _deviceUid = value;
    refresh();
  }

  /// Carga la primera pagina. Nunca lanza: los fallos quedan en
  /// [errorMessage]. Con datos previos la lista se reemplaza solo si
  /// la consulta tiene exito (un fallo conserva lo mostrado).
  Future<void> refresh() async {
    if (_fetching) return;
    _fetching = true;
    final firstLoad = _fetchedAt == null;
    if (firstLoad) {
      _status = ActivityLoadStatus.loading;
    }
    notifyListeners();
    try {
      final page = await _fetchPage(0);
      _events = page.events;
      _total = page.total;
      _fetchedAt = _now();
      _errorMessage = null;
      _status = ActivityLoadStatus.ready;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      _status = _fetchedAt == null
          ? ActivityLoadStatus.error
          : ActivityLoadStatus.ready;
    } on FormatException catch (e) {
      _errorMessage = e.message;
      _status = _fetchedAt == null
          ? ActivityLoadStatus.error
          : ActivityLoadStatus.ready;
    } finally {
      _fetching = false;
      notifyListeners();
    }
  }

  /// Carga la pagina siguiente y la anexa. Sin efecto si no queda
  /// historial o si ya hay una consulta en vuelo.
  Future<void> loadMore() async {
    if (_fetching || !hasMore) return;
    _fetching = true;
    notifyListeners();
    try {
      final page = await _fetchPage(_events.length);
      _events = [..._events, ...page.events];
      _total = page.total;
      _fetchedAt = _now();
      _errorMessage = null;
      _status = ActivityLoadStatus.ready;
    } on ApiException catch (e) {
      _errorMessage = e.message;
    } on FormatException catch (e) {
      _errorMessage = e.message;
    } finally {
      _fetching = false;
      notifyListeners();
    }
  }

  Future<ActivityPage> _fetchPage(int offset) {
    return _service.getActivity(
      eventTypes: _eventTypes,
      deviceUid: _deviceUid,
      since: _since,
      limit: pageSize,
      offset: offset,
    );
  }
}
