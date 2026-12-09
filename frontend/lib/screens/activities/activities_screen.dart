/// Registro de actividad de la sala: barra de filtros + tarjetas.
///
/// Consulta real al backend (GET /api/activity): eventos de pantallas
/// (encendida / en espera / conectado / desconectado) y de contenido
/// (la pantalla confirma reproducir otro medio, con el usuario que lo
/// asigno). Barra [CauceFilterBar]: busqueda en vivo sobre el texto de
/// los eventos cargados y panel de filtros (dispositivo, categoria,
/// rango de fecha); la recarga es el pull / scroll-arriba.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../controllers/activity_controller.dart';
import '../../controllers/devices_controller.dart';
import '../../core/theme/cauce_colors.dart';
import '../../core/theme/cauce_theme.dart';
import '../../core/utils/date_labels.dart';
import '../../models/activity_event.dart';
import '../../widgets/cauce_filter_bar.dart';
import '../../widgets/cauce_headers.dart';
import '../../widgets/organic_background.dart';

/// Coincidencia de texto de un evento con la busqueda en vivo:
/// dispositivo, tipo, valores, medios y actor, tal como se ven en la
/// tarjeta.
bool _eventMatchesQuery(ActivityEvent event, String query) {
  final parts = [
    event.deviceName,
    event.deviceUid,
    event.eventType,
    event.title,
    event.previousValue,
    event.newValue,
    event.previousMediaName,
    event.newMediaName,
    event.actor,
  ];
  return parts.any((part) => part?.toLowerCase().contains(query) ?? false);
}

class ActivitiesScreen extends StatefulWidget {
  const ActivitiesScreen({super.key});

  @override
  State<ActivitiesScreen> createState() => _ActivitiesScreenState();
}

class _ActivitiesScreenState extends State<ActivitiesScreen> {
  /// Busqueda en vivo sobre el texto de los eventos cargados (la
  /// duena de la letra es [CauceFilterBar]).
  String _query = '';

  @override
  void initState() {
    super.initState();
    // El shell monta todas las pestanas desde el arranque: esta carga
    // inicial ocurre una vez; despues el pull-to-refresh y los cambios
    // de filtro traen datos al dia.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<ActivityController>().refresh();
      context.read<DevicesController>().ensureLoaded();
    });
  }

  /// Panel de filtros de la seccion: dispositivo (picker existente),
  /// categoria y rango de fecha; las opciones aplican en vivo.
  Future<void> _openFilters(ActivityController activity) async {
    final devices = context.read<DevicesController>().devices;
    await showCauceFilterSheet(
      context,
      children: (rebuild) {
        final selectedDevice = activity.deviceUid == null
            ? null
            : devices
                  .where((d) => d.deviceUid == activity.deviceUid)
                  .firstOrNull;
        return [
          Row(
          children: [
            const Icon(
              Icons.devices,
              size: 18,
              color: CauceColors.peachOnSurfaceVariant,
            ),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'DISPOSITIVO',
                style: TextStyle(
                  fontFamily: CauceTheme.bodyFont,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                  color: CauceColors.darkTeal,
                ),
              ),
            ),
            _DevicePicker(
              activity: activity,
              label: selectedDevice?.name ?? activity.deviceUid ?? 'Todos',
            ),
          ],
        ),
        const SizedBox(height: 16),
        CauceFilterGroup<ActivityFilter>(
          title: 'CATEGORIA',
          choices: [
            CauceFilterChoice(ActivityFilter.all, 'Todos'),
            CauceFilterChoice(ActivityFilter.screens, 'Pantallas'),
            CauceFilterChoice(ActivityFilter.content, 'Contenido'),
          ],
          selected: activity.filter,
          onSelected: (value) {
            activity.filter = value;
            rebuild();
          },
        ),
        const SizedBox(height: 16),
        CauceFilterGroup<ActivityDateRange>(
          title: 'FECHA',
          choices: [
            CauceFilterChoice(ActivityDateRange.today, 'Hoy'),
            CauceFilterChoice(ActivityDateRange.week, '7 dias'),
            CauceFilterChoice(ActivityDateRange.month, '30 dias'),
            CauceFilterChoice(ActivityDateRange.all, 'Todo'),
          ],
          selected: activity.dateRange,
          onSelected: (value) {
            activity.dateRange = value;
            rebuild();
          },
        ),
        ];
      },
    );
  }

  /// Nombre legible del dispositivo filtrado para la capsula resumen.
  String _deviceLabel(ActivityController activity) {
    final devices = context.read<DevicesController>().devices;
    for (final d in devices) {
      if (d.deviceUid == activity.deviceUid) return d.name;
    }
    return activity.deviceUid ?? '';
  }

  @override
  Widget build(BuildContext context) {
    final activity = context.watch<ActivityController>();
    return Stack(
      children: [
        const ColoredBox(color: CauceColors.peachSurface),
        const OrganicBackground(
          topRight: false,
          bottomLeft: true,
          baseColor: CauceColors.peachSurface,
        ),
        Column(
          children: [
            // Mismo encabezado compartido que Dispositivos y
            // Biblioteca: coherencia visual entre pestanas.
            TabHeader(
              title: 'Actividad',
              onAvatarTap: () => Navigator.of(context).pushNamed('/profile'),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () => activity.refresh(),
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      CauceFilterBar(
                        query: _query,
                        searchHint: 'Buscar en el registro de sala...',
                        onQueryChanged: (value) =>
                            setState(() => _query = value),
                        onOpenFilters: () => _openFilters(activity),
                        activeFilters: [
                          if (activity.deviceUid != null)
                            CauceActiveFilter(
                              label: _deviceLabel(activity),
                              onRemove: () => activity.deviceUid = null,
                            ),
                          if (activity.filter != ActivityFilter.all)
                            CauceActiveFilter(
                              label: activity.filter == ActivityFilter.screens
                                  ? 'Pantallas'
                                  : 'Contenido',
                              onRemove: () =>
                                  activity.filter = ActivityFilter.all,
                            ),
                          if (activity.dateRange != ActivityDateRange.all)
                            CauceActiveFilter(
                              label: switch (activity.dateRange) {
                                ActivityDateRange.today => 'Hoy',
                                ActivityDateRange.week => '7 dias',
                                ActivityDateRange.month => '30 dias',
                                ActivityDateRange.all => '',
                              },
                              onRemove: () =>
                                  activity.dateRange = ActivityDateRange.all,
                            ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      switch (activity.status) {
                        ActivityLoadStatus.loading => const _LoadingCard(),
                        ActivityLoadStatus.error => _ErrorCard(
                          message: activity.errorMessage,
                          onRetry: activity.refresh,
                        ),
                        _ => _EventSection(
                          activity: activity,
                          query: _query.trim().toLowerCase(),
                        ),
                      },
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _DevicePicker extends StatelessWidget {
  const _DevicePicker({required this.activity, required this.label});

  final ActivityController activity;
  final String label;

  /// Valor centinela de la opcion "Todos": un PopupMenuItem con value
  /// null no puede (re)seleccionarse (Flutter lo interpreta como menu
  /// cerrado sin seleccion y nunca llama a onSelected), asi que el
  /// filtro "todos los dispositivos" viaja como cadena vacia y se
  /// traduce a null al aplicarlo.
  static const _allDevices = '';

  @override
  Widget build(BuildContext context) {
    final devices = context.watch<DevicesController>().devices;
    return PopupMenuButton<String>(
      initialValue: activity.deviceUid ?? _allDevices,
      onSelected: (value) =>
          activity.deviceUid = value == _allDevices ? null : value,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      constraints: const BoxConstraints(minWidth: 220),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: CauceColors.peachSurfaceContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamily: CauceTheme.bodyFont,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: CauceColors.creamPrimary,
              ),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.expand_more, size: 16),
          ],
        ),
      ),
      itemBuilder: (context) => [
        const PopupMenuItem<String>(
          value: _allDevices,
          child: Text('Todos'),
        ),
        for (final device in devices)
          PopupMenuItem<String>(
            value: device.deviceUid,
            child: Text(
              device.name,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontFamily: CauceTheme.bodyFont),
            ),
          ),
      ],
    );
  }
}

// --- Listado de eventos ---

class _EventSection extends StatelessWidget {
  const _EventSection({required this.activity, this.query = ''});

  final ActivityController activity;

  /// Busqueda en vivo: filtra el texto de los eventos ya cargados.
  final String query;

  @override
  Widget build(BuildContext context) {
    final events = query.isEmpty
        ? activity.events
        : activity.events
              .where((event) => _eventMatchesQuery(event, query))
              .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Text(
              'Registro de sala',
              style: TextStyle(
                fontFamily: CauceTheme.displayFont,
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: CauceColors.peachOnSurface,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: CauceColors.creamPrimary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '${activity.total} evento${activity.total == 1 ? '' : 's'}',
                style: const TextStyle(
                  fontFamily: CauceTheme.bodyFont,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: CauceColors.creamPrimary,
                ),
              ),
            ),
            const Spacer(),
          ],
        ),
        if (activity.errorMessage != null) ...[
          const SizedBox(height: 8),
          _StaleBanner(message: activity.errorMessage!),
        ],
        const SizedBox(height: 8),
        if (events.isEmpty)
          _EmptyCard(
            message: query.isEmpty
                ? null
                : 'Ningun evento coincide con la busqueda.',
          )
        else ...[
          for (final event in events) ...[
            _EventCard(event: event),
            const SizedBox(height: 10),
          ],
          _LoadMoreButton(activity: activity),
        ],
      ],
    );
  }
}

/// Error con datos previos: la lista se conserva pero se anota el
/// fallo del ultimo sondeo.
class _StaleBanner extends StatelessWidget {
  const _StaleBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: CauceColors.peachErrorContainer.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          const Icon(Icons.wifi_off, size: 16, color: CauceColors.maroon),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                fontFamily: CauceTheme.bodyFont,
                fontSize: 12,
                color: CauceColors.maroon,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EventCard extends StatelessWidget {
  const _EventCard({required this.event});

  final ActivityEvent event;

  Color get _accent {
    if (event.isMediaChange) return CauceColors.creamPrimary;
    if (event.isStatusChange) {
      return event.newValue == 'online'
          ? CauceColors.darkTeal
          : CauceColors.maroon;
    }
    // Estado de pantalla: encendida (teal) o en espera (ambar).
    return event.newValue == 'idle' ? CauceColors.alert : CauceColors.darkTeal;
  }

  Color get _iconBackground => _accent.withValues(alpha: 0.12);

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final timeLines = _timeLines(event.createdAt, now);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 4),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: _iconBackground,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(event.icon, size: 20, color: _accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            event.title,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: CauceTheme.displayFont,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: CauceColors.peachOnSurface,
                            ),
                          ),
                          Text(
                            event.deviceName,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: CauceTheme.bodyFont,
                              fontSize: 12,
                              color: CauceColors.peachOnSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        for (var i = 0; i < timeLines.length; i++)
                          Text(
                            timeLines[i],
                            style: TextStyle(
                              fontFamily: CauceTheme.bodyFont,
                              fontSize: i == 0 ? 12 : 11,
                              fontWeight: i == 0
                                  ? FontWeight.w700
                                  : FontWeight.w400,
                              color: i == 0
                                  ? _accent
                                  : CauceColors.peachOnSurfaceVariant,
                            ),
                          ),
                        Text(
                          event.relativeTime(now),
                          style: TextStyle(
                            fontFamily: CauceTheme.bodyFont,
                            fontSize: 10,
                            color: CauceColors.peachOnSurfaceVariant
                                .withValues(alpha: 0.7),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                if (event.isMediaChange) ...[
                  const SizedBox(height: 6),
                  Text(
                    _contentDescription(),
                    style: const TextStyle(
                      fontFamily: CauceTheme.bodyFont,
                      fontSize: 13,
                      height: 1.4,
                      color: CauceColors.peachOnSurface,
                    ),
                  ),
                ],
                if (event.actor != null) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      const Icon(
                        Icons.person_outline,
                        size: 14,
                        color: CauceColors.peachOnSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          'Asignado por ${event.actor}',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: CauceTheme.bodyFont,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: CauceColors.peachOnSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Lineas de tiempo de la tarjeta: el mismo dia solo la hora
  /// (`14:05`); en dias anteriores fecha y hora, para poder leer la
  /// hora exacta sin calcularla desde el transcurrido.
  List<String> _timeLines(DateTime createdAt, DateTime now) {
    final local = createdAt.toLocal();
    final today = DateTime(now.year, now.month, now.day);
    String two(int n) => n.toString().padLeft(2, '0');
    final hour = '${two(local.hour)}:${two(local.minute)}';
    if (!local.isBefore(today)) return [hour];
    return [shortLocalDate(local), hour];
  }

  String _contentDescription() {
    final current = event.currentMediaLabel;
    final previous = event.previousMediaLabel;
    if (current == null) {
      return previous == null
          ? 'La pantalla dejo de reportar contenido.'
          : 'Dejo de reportar contenido (antes: $previous).';
    }
    return previous == null
        ? 'Ahora reproduce: $current'
        : 'Ahora reproduce: $current (antes: $previous)';
  }
}

class _LoadMoreButton extends StatelessWidget {
  const _LoadMoreButton({required this.activity});

  final ActivityController activity;

  @override
  Widget build(BuildContext context) {
    final remaining = activity.total - activity.events.length;
    return Column(
      children: [
        OutlinedButton.icon(
          onPressed: activity.isRefreshing ? null : activity.loadMore,
          style: OutlinedButton.styleFrom(
            backgroundColor: CauceColors.peachSurfaceContainer,
            foregroundColor: CauceColors.peachOnSurface,
            side: BorderSide(
              color: CauceColors.peachOnSurfaceVariant.withValues(alpha: 0.15),
            ),
            padding: const EdgeInsets.symmetric(vertical: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          icon: activity.isRefreshing
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(
                  Icons.history,
                  size: 20,
                  color: CauceColors.creamPrimary,
                ),
          label: Text(
            'Cargar eventos anteriores ($remaining restante'
            '${remaining == 1 ? '' : 's'})',
            style: const TextStyle(fontFamily: CauceTheme.bodyFont, fontSize: 14),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Mostrando ${activity.events.length} de ${activity.total} '
          'registros',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: CauceTheme.bodyFont,
            fontSize: 11,
            color: CauceColors.peachOnSurfaceVariant.withValues(alpha: 0.6),
          ),
        ),
      ],
    );
  }
}

// --- Estados ---

class _LoadingCard extends StatelessWidget {
  const _LoadingCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(32),
      decoration: BoxDecoration(
        color: CauceColors.peachSurfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
      ),
      child: const Center(
        child: CircularProgressIndicator(),
      ),
    );
  }
}

class _EmptyCard extends StatelessWidget {
  const _EmptyCard({this.message});

  /// Mensaje alternativo (p. ej. sin coincidencias de busqueda);
  /// null = vacio por defecto del registro.
  final String? message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: CauceColors.peachSurfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          const Icon(
            Icons.event_note_outlined,
            size: 36,
            color: CauceColors.creamTertiary,
          ),
          const SizedBox(height: 8),
          Text(
            message ?? 'Sin eventos en el registro',
            style: const TextStyle(
              fontFamily: CauceTheme.displayFont,
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: CauceColors.peachOnSurface,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'No hay actividad que coincida con estos filtros.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: CauceTheme.bodyFont,
              fontSize: 12,
              color: CauceColors.peachOnSurfaceVariant.withValues(alpha: 0.8),
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message, required this.onRetry});

  final String? message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: CauceColors.peachSurfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          const Icon(
            Icons.wifi_off,
            size: 36,
            color: CauceColors.maroon,
          ),
          const SizedBox(height: 8),
          const Text(
            'No se pudo cargar el registro',
            style: TextStyle(
              fontFamily: CauceTheme.displayFont,
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: CauceColors.peachOnSurface,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            message ?? 'El servidor Cauce no responde.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: CauceTheme.bodyFont,
              fontSize: 12,
              color: CauceColors.peachOnSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text('Reintentar'),
          ),
        ],
      ),
    );
  }
}
