/// Pantalla de Inicio.
///
/// El inventario de dispositivos, sus estados y las metricas provienen
/// de la API ([DevicesController]). La seccion de actividad reciente
/// sigue usando datos estaticos de demostracion hasta que el backend
/// exponga un modulo de eventos visible para el mediador.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app.dart';
import '../../controllers/devices_controller.dart';
import '../../controllers/media_library_controller.dart';
import '../../core/theme/cauce_colors.dart';
import '../../core/theme/cauce_theme.dart';
import '../../data/demo_data.dart';
import '../../models/device.dart';
import '../../models/media.dart';
import '../../widgets/cauce_headers.dart';
import '../../widgets/organic_background.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

/// Filtro activo de la lista de dispositivos del Home, controlado por
/// las pastillas del resumen general.
enum _DeviceFilter { total, activos, espera, desconectados }

class _HomeScreenState extends State<HomeScreen> {
  /// Filtro seleccionado; por defecto, el total de dispositivos
  /// registrados.
  _DeviceFilter _filter = _DeviceFilter.total;

  /// Tocar de nuevo la pastilla del filtro activo lo desactiva y
  /// vuelve al filtro general de dispositivos registrados.
  void _selectFilter(_DeviceFilter filter) {
    setState(() {
      _filter = filter == _DeviceFilter.total || _filter == filter
          ? _DeviceFilter.total
          : filter;
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<DevicesController>().ensureLoaded();
      // La biblioteca resuelve el nombre del medio en reproduccion
      // que reporta el heartbeat de cada dispositivo.
      context.read<MediaLibraryController>().ensureLoaded();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        const ColoredBox(color: CauceColors.peachSurface),
        const OrganicBackground(
          topRight: true,
          bottomLeft: false,
          baseColor: CauceColors.peachSurface,
        ),
        Column(
          children: [
            TabHeader(
              title: 'Inicio',
              onAvatarTap: () =>
                  Navigator.of(context).pushNamed(Routes.profile),
            ),
            Expanded(
              child: Consumer<DevicesController>(
                builder: (context, controller, _) {
                  return RefreshIndicator(
                    color: CauceColors.peachPrimary,
                    onRefresh: () => controller.refresh(),
                    child: SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(24, 16, 24, 96),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Subtitulo, total registrado y las tres
                          // pastillas con el estado general de la sala.
                          _GeneralSummary(
                            total: controller.devices.length,
                            active: controller.activeCount,
                            standby: controller.standbyCount,
                            offline: controller.offlineCount,
                            selected: _filter,
                            onFilterChanged: _selectFilter,
                          ),
                          const SizedBox(height: 24),
                          _DevicesSection(
                            filter: _filter,
                            devices: controller.devices,
                            media: context
                                .watch<MediaLibraryController>()
                                .media,
                            loading:
                                controller.status == DevicesLoadStatus.loading,
                            errorMessage:
                                controller.status == DevicesLoadStatus.error
                                ? controller.errorMessage
                                : null,
                            onRetry: () => controller.refresh(),
                          ),
                          const SizedBox(height: 24),
                          const _RecentActivitySection(),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Resumen general de la sala: subtitulo, total de dispositivos
/// registrados y las tres pastillas de estado (icono + numero, sin
/// palabras: cada estado se reconoce por su iconografia). Todas las
/// pastillas son clicables y activan el filtro de la lista de
/// dispositivos de abajo; la seleccionada cambia de color.
class _GeneralSummary extends StatelessWidget {
  const _GeneralSummary({
    required this.total,
    required this.active,
    required this.standby,
    required this.offline,
    required this.selected,
    required this.onFilterChanged,
  });

  final int total;
  final int active;
  final int standby;
  final int offline;
  final _DeviceFilter selected;
  final ValueChanged<_DeviceFilter> onFilterChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'RESUMEN GENERAL',
          style: TextStyle(
            fontFamily: CauceTheme.displayFont,
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: CauceColors.peachOnSurface,
          ),
        ),
        const SizedBox(height: 12),
        // Total registrado: pastilla a todo el ancho y mas grande que
        // las de estado; es el filtro por defecto de la lista.
        Semantics(
          button: true,
          selected: selected == _DeviceFilter.total,
          child: _FilterPill(
            selected: selected == _DeviceFilter.total,
            background: CauceColors.peachSurfaceContainer,
            selectedBackground: CauceColors.teal,
            onTap: () => onFilterChanged(_DeviceFilter.total),
            child: Container(
              width: double.infinity,
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Text(
                '$total dispositivos registrados',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: CauceTheme.displayFont,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: selected == _DeviceFilter.total
                      ? CauceColors.cream
                      : CauceColors.peachOnSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _MetricBadge(
                icon: Icons.check_circle,
                label: 'activos',
                value: '$active',
                iconColor: CauceColors.success,
                background: CauceColors.peachSurfaceContainer,
                valueColor: CauceColors.peachOnSurface,
                selected: selected == _DeviceFilter.activos,
                selectedBackground: CauceColors.success,
                selectedContentColor: CauceColors.cream,
                onTap: () => onFilterChanged(_DeviceFilter.activos),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _MetricBadge(
                icon: Icons.pause_circle_filled,
                label: 'en espera',
                value: '$standby',
                iconColor: CauceColors.alert,
                background: CauceColors.peachSurfaceContainerHighest,
                valueColor: const Color(0xFF8A5A00),
                selected: selected == _DeviceFilter.espera,
                selectedBackground: CauceColors.alert,
                selectedContentColor: CauceColors.brown,
                onTap: () => onFilterChanged(_DeviceFilter.espera),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _MetricBadge(
                icon: Icons.cancel,
                label: 'desconectados',
                value: '$offline',
                iconColor: CauceColors.error,
                background: CauceColors.peachSurfaceContainerHigh,
                valueColor: CauceColors.error,
                selected: selected == _DeviceFilter.desconectados,
                selectedBackground: CauceColors.error,
                selectedContentColor: CauceColors.cream,
                onTap: () => onFilterChanged(_DeviceFilter.desconectados),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Pastilla de estado general: icono del estado arriba y numero abajo.
/// Sin texto: el significado lo da el icono; la semántica sí conserva
/// la etiqueta para lectores de pantalla. Clicable: activa su filtro
/// en la lista de dispositivos y cambia de color al quedar
/// seleccionada.
class _MetricBadge extends StatelessWidget {
  const _MetricBadge({
    required this.icon,
    required this.label,
    required this.value,
    required this.iconColor,
    required this.background,
    required this.valueColor,
    required this.selected,
    required this.selectedBackground,
    required this.selectedContentColor,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color iconColor;
  final Color background;
  final Color valueColor;
  final bool selected;
  final Color selectedBackground;
  final Color selectedContentColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$value $label',
      button: true,
      selected: selected,
      child: ExcludeSemantics(
        child: _FilterPill(
          selected: selected,
          background: background,
          selectedBackground: selectedBackground,
          onTap: onTap,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Column(
              children: [
                Icon(
                  icon,
                  size: 24,
                  color: selected ? selectedContentColor : iconColor,
                ),
                const SizedBox(height: 4),
                Text(
                  value,
                  style: TextStyle(
                    fontFamily: CauceTheme.displayFont,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: selected ? selectedContentColor : valueColor,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Pastilla clicable del resumen: fondo inactivo [background] y fondo
/// activo [selectedBackground] cuando su filtro esta seleccionado.
class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.selected,
    required this.background,
    required this.selectedBackground,
    required this.onTap,
    required this.child,
  });

  final bool selected;
  final Color background;
  final Color selectedBackground;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: selected ? selectedBackground : background,
        borderRadius: BorderRadius.circular(22),
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: onTap,
          child: child,
        ),
      ),
    );
  }
}

class _DevicesSection extends StatelessWidget {
  const _DevicesSection({
    required this.devices,
    required this.filter,
    required this.media,
    required this.loading,
    required this.errorMessage,
    required this.onRetry,
  });

  final List<Device> devices;

  /// Filtro activo de las pastillas del resumen general.
  final _DeviceFilter filter;

  /// Biblioteca para resolver el nombre del medio en reproduccion.
  final List<Media> media;
  final bool loading;
  final String? errorMessage;
  final VoidCallback? onRetry;

  /// Indica si el dispositivo entra en el filtro activo.
  static bool _matchesFilter(Device device, _DeviceFilter filter) {
    switch (filter) {
      case _DeviceFilter.total:
        return true;
      case _DeviceFilter.activos:
        return device.isActive;
      case _DeviceFilter.espera:
        return device.isStandby;
      case _DeviceFilter.desconectados:
        return !device.isOnline;
    }
  }

  /// Orden alfabetico por nombre, sin distinguir mayusculas.
  static int _compareNames(Device a, Device b) =>
      a.name.toLowerCase().compareTo(b.name.toLowerCase());

  @override
  Widget build(BuildContext context) {
    final Widget list;
    if (loading && devices.isEmpty) {
      list = const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(
          child: CircularProgressIndicator(color: CauceColors.peachPrimary),
        ),
      );
    } else if (errorMessage != null && devices.isEmpty) {
      list = _SectionError(message: errorMessage!, onRetry: onRetry);
    } else if (devices.isEmpty) {
      list = const _EmptyDevices();
    } else {
      final filtered = devices
          .where((device) => _matchesFilter(device, filter))
          .toList()
        ..sort(_compareNames);
      list = filtered.isEmpty
          ? const _EmptyFiltered()
          : _DeviceGroups(devices: filtered, media: media);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'DISPOSITIVOS',
          style: TextStyle(
            fontFamily: CauceTheme.displayFont,
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: CauceColors.peachOnSurface,
          ),
        ),
        const SizedBox(height: 6),
        list,
      ],
    );
  }
}

/// Lista agrupada por tipo: texto pequeno y claro con el nombre de la
/// categoria y, debajo, sus dispositivos en orden alfabetico. Una barra
/// horizontal divide las categorias; la agrupacion se conserva con
/// cualquier filtro activo y solo aparecen categorias con dispositivos
/// que cumplen el filtro.
class _DeviceGroups extends StatelessWidget {
  const _DeviceGroups({required this.devices, required this.media});

  /// Dispositivos ya filtrados y ordenados por nombre.
  final List<Device> devices;

  /// Biblioteca para resolver el nombre del medio en reproduccion.
  final List<Media> media;

  @override
  Widget build(BuildContext context) {
    // Agrupo por etiqueta de tipo; el orden de insercion del mapa
    // conserva la lista ya ordenada por nombre dentro de cada grupo.
    final groups = <String, List<Device>>{};
    for (final device in devices) {
      (groups[device.typeLabel] ??= []).add(device);
    }
    final categories = groups.keys.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < categories.length; i++) ...[
          if (i > 0) const _CategoryDivider(),
          _CategoryHeader(label: categories[i]),
          for (final device in groups[categories[i]]!)
            _StationRow(device: device, media: media),
        ],
      ],
    );
  }
}

/// Encabezado de categoria: texto pequeno y claro con el nombre del
/// tipo, antes de la lista de dispositivos de esa categoria.
class _CategoryHeader extends StatelessWidget {
  const _CategoryHeader({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 8),
      child: Text(
        label,
        style: const TextStyle(
          fontFamily: CauceTheme.bodyFont,
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.3,
          color: CauceColors.peachOnSurfaceVariant,
        ),
      ),
    );
  }
}

/// Barra horizontal clara que separa las categorias de la lista.
class _CategoryDivider extends StatelessWidget {
  const _CategoryDivider();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 14),
      child: Divider(
        height: 1,
        thickness: 1.5,
        color: CauceColors.peachSurfaceDim,
      ),
    );
  }
}

/// Estado vacio de la lista cuando el filtro activo de las pastillas
/// no arroja dispositivos.
class _EmptyFiltered extends StatelessWidget {
  const _EmptyFiltered();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: CauceColors.peachSurfaceContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.filter_alt_off,
            size: 22,
            color: CauceColors.peachSecondary,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'No hay dispositivos en este estado.',
              style: const TextStyle(
                fontFamily: CauceTheme.bodyFont,
                fontSize: 12,
                height: 1.4,
                color: CauceColors.peachOnSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionError extends StatelessWidget {
  const _SectionError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: CauceColors.peachSurfaceContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          const Icon(Icons.wifi_off, size: 26, color: CauceColors.maroon),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: CauceTheme.bodyFont,
              fontSize: 12,
              height: 1.4,
              color: CauceColors.peachOnSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          TextButton(onPressed: onRetry, child: const Text('Reintentar')),
        ],
      ),
    );
  }
}

class _EmptyDevices extends StatelessWidget {
  const _EmptyDevices();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: CauceColors.peachSurfaceContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.devices_other,
            size: 22,
            color: CauceColors.peachSecondary,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Todavia no hay dispositivos registrados en el servidor.',
              style: TextStyle(
                fontFamily: CauceTheme.bodyFont,
                fontSize: 12,
                height: 1.4,
                color: CauceColors.peachOnSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StationRow extends StatelessWidget {
  const _StationRow({required this.device, required this.media});

  final Device device;

  /// Biblioteca para resolver el nombre del medio en reproduccion.
  final List<Media> media;

  @override
  Widget build(BuildContext context) {
    final offline = !device.isOnline;
    final idle = device.deviceState == 'idle';
    final statusColor = offline
        ? CauceColors.error
        : idle
        ? CauceColors.peachPrimaryContainer
        : CauceColors.teal;
    // Nombre arriba y medio en reproduccion abajo; si no reporta,
    // el tipo del inventario como linea secundaria.
    final playing = playingMedia(device, media);
    final secondaryColor = offline
        ? CauceColors.peachOnSecondaryContainer
        : CauceColors.peachOnSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: offline
            ? CauceColors.peachSecondaryContainer
            : CauceColors.peachSurfaceContainer,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => Navigator.of(
            context,
          ).pushNamed(Routes.deviceDetail, arguments: device),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: offline
                        ? CauceColors.cream
                        : CauceColors.peachSurfaceContainerHigh,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: offline
                      ? const Icon(
                          Icons.tv_off,
                          size: 18,
                          color: CauceColors.maroon,
                        )
                      : Icon(
                          device.typeIcon,
                          size: 18,
                          color: CauceColors.peachSecondary,
                        ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        device.name,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: CauceTheme.displayFont,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: offline
                              ? CauceColors.peachOnSecondaryContainer
                              : CauceColors.peachOnSurface,
                        ),
                      ),
                      if (playing != null)
                        Row(
                          children: [
                            Icon(
                              playing.playingIcon,
                              size: 14,
                              color: playing.isVideo
                                  ? CauceColors.error
                                  : secondaryColor,
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                playing.name,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontFamily: CauceTheme.bodyFont,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                  color: secondaryColor,
                                ),
                              ),
                            ),
                          ],
                        )
                      else
                        Text(
                          device.typeLabel,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: CauceTheme.bodyFont,
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: secondaryColor,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: statusColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  device.statusLabel,
                  style: TextStyle(
                    fontFamily: CauceTheme.displayFont,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: statusColor,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RecentActivitySection extends StatelessWidget {
  const _RecentActivitySection();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Text(
              'ACTIVIDAD RECIENTE',
              style: TextStyle(
                fontFamily: CauceTheme.displayFont,
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: CauceColors.peachOnSurface,
              ),
            ),
            const Spacer(),
            Text(
              'Ultimos 30 min',
              style: TextStyle(
                fontFamily: CauceTheme.bodyFont,
                fontSize: 12,
                color: CauceColors.peachOnSurfaceVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: CauceColors.peachSurfaceContainer,
            borderRadius: BorderRadius.circular(26),
          ),
          child: Column(
            children: [
              for (var i = 0; i < DemoData.recentActivity.length; i++) ...[
                if (i > 0) const SizedBox(height: 10),
                _RecentActivityItem(item: DemoData.recentActivity[i]),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _RecentActivityItem extends StatelessWidget {
  const _RecentActivityItem({required this.item});

  final DemoActivity item;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: CauceColors.peachSurfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: CauceColors.cream,
              shape: BoxShape.circle,
            ),
            child: Icon(item.icon, size: 18, color: CauceColors.teal),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: CauceTheme.displayFont,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: CauceColors.peachOnSurface,
                  ),
                ),
                Text(
                  item.subtitle,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: CauceTheme.bodyFont,
                    fontSize: 11,
                    color: CauceColors.peachOnSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            item.relativeTime,
            style: const TextStyle(
              fontFamily: CauceTheme.bodyFont,
              fontSize: 11,
              color: CauceColors.peachOnSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
