/// Pestana Dispositivos: inventario registrado en el backend.
///
/// La lista y el estado de cada dispositivo (conectividad + estado
/// operativo) provienen de GET /api/devices a traves de
/// [DevicesController]. La busqueda (en vivo) y los filtros de estado
/// y tipo aplican en memoria; las acciones por tarjeta todavia no
/// estan conectadas a la API. El Control Maestro usa el endpoint
/// maestro POST/GET /api/room/power (ver backend/docs/room_master.md):
/// enciende/apaga todos los dispositivos del inventario verificando
/// el PIN del operador.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app.dart';
import '../../controllers/devices_controller.dart';
import '../../controllers/media_library_controller.dart';
import '../../controllers/room_controller.dart';
import '../../core/capabilities.dart';
import '../../core/theme/cauce_colors.dart';
import '../../core/theme/cauce_theme.dart';
import '../../models/device.dart';
import '../../models/media.dart';
import '../../models/room_power.dart';
import '../../widgets/cauce_filter_bar.dart';
import '../../widgets/cauce_headers.dart';
import '../../widgets/identity_widgets.dart';
import '../../widgets/organic_background.dart';
import '../../widgets/stale_data_notice.dart';

/// Filtro de estado operativo del inventario (misma semantica que las
/// pildoras del Inicio: [Device.isActive] / [Device.isStandby] /
/// conectividad del heartbeat).
enum _DeviceStatusFilter { any, activos, espera, desconectados }

/// Filtro por tipo de dispositivo sobre `device.type` (tipos del
/// vocabulario de registro: TV, visor VR, tablet; el resto cae en
/// "otros").
enum _DeviceTypeFilter { any, tv, vr, tablet, other }

bool _matchesType(String type, _DeviceTypeFilter filter) {
  final t = type.trim().toLowerCase();
  final isTv = t.contains('tv');
  final isVr = t == 'visor_vr' || t == 'vr';
  final isTablet = t.contains('tablet');
  switch (filter) {
    case _DeviceTypeFilter.any:
      return true;
    case _DeviceTypeFilter.tv:
      return isTv;
    case _DeviceTypeFilter.vr:
      return isVr;
    case _DeviceTypeFilter.tablet:
      return isTablet;
    case _DeviceTypeFilter.other:
      return !isTv && !isVr && !isTablet;
  }
}

class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key});

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  /// Busqueda en vivo (la duena de la letra es [CauceFilterBar]).
  String _query = '';

  _DeviceStatusFilter _statusFilter = _DeviceStatusFilter.any;
  _DeviceTypeFilter _typeFilter = _DeviceTypeFilter.any;

  /// El Control Maestro nace cerrado: las acciones de sala solo se
  /// despliegan al expandir la tarjeta.
  bool _masterExpanded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<DevicesController>().ensureLoaded();
      // La biblioteca resuelve el nombre del medio en reproduccion
      // (el heartbeat reporta el id) en las tarjetas del inventario.
      context.read<MediaLibraryController>().ensureLoaded();
    });
  }

  void _notAvailable(BuildContext context) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Las operaciones sobre dispositivos llegan en una fase posterior.',
        ),
      ),
    );
  }

  /// Confirmacion antes de disparar la orden maestra: afecta a toda
  /// la sala, no a un dispositivo. El sheet pide el PIN del operador
  /// (freno contra pulsaciones accidentales) y solo cierra con exito
  /// cuando el servidor acepta la orden; los fallos quedan dentro.
  Future<void> _confirmRoomPower(RoomPowerAction action) async {
    final deviceCount = context.read<DevicesController>().devices.length;
    final fired = await showModalBottomSheet<bool>(
      context: context,
      // Con el teclado abierto el sheet debe poder subir encima de
      // el (isScrollControlled) y respetar los viewInsets.
      isScrollControlled: true,
      backgroundColor: CauceColors.cream,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _MasterConfirmSheet(
        action: action,
        deviceCount: deviceCount,
      ),
    );
    if (!mounted || fired != true) return;
    // El job fue aceptado (202): se publica el mensaje del
    // controlador; el progreso se sondea solo y la lista refleja el
    // estado real de cada equipo via heartbeat.
    final room = context.read<RoomController>();
    final message = room.message;
    if (message != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  List<Device> _filtered(List<Device> devices) {
    final query = _query.trim().toLowerCase();
    return devices.where((d) {
      if (query.isNotEmpty &&
          !(d.name.toLowerCase().contains(query) ||
              d.type.toLowerCase().contains(query) ||
              d.deviceUid.toLowerCase().contains(query) ||
              (d.ipAddress ?? '').contains(query))) {
        return false;
      }
      switch (_statusFilter) {
        case _DeviceStatusFilter.any:
          break;
        case _DeviceStatusFilter.activos:
          if (!d.isActive) return false;
        case _DeviceStatusFilter.espera:
          if (!d.isStandby) return false;
        case _DeviceStatusFilter.desconectados:
          if (d.isOnline) return false;
      }
      return _matchesType(d.type, _typeFilter);
    }).toList();
  }

  /// Panel de filtros de la seccion: estado operativo y tipo, con
  /// conteos sobre el inventario completo. Las opciones aplican en
  /// vivo; "Listo" cierra el panel.
  Future<void> _openFilters() async {
    final devices = context.read<DevicesController>().devices;
    int countStatus(_DeviceStatusFilter filter) => devices
        .where((d) {
          switch (filter) {
            case _DeviceStatusFilter.any:
              return true;
            case _DeviceStatusFilter.activos:
              return d.isActive;
            case _DeviceStatusFilter.espera:
              return d.isStandby;
            case _DeviceStatusFilter.desconectados:
              return !d.isOnline;
          }
        })
        .length;
    int countType(_DeviceTypeFilter filter) =>
        devices.where((d) => _matchesType(d.type, filter)).length;

    await showCauceFilterSheet(
      context,
      children: (rebuild) => [
        CauceFilterGroup<_DeviceStatusFilter>(
          title: 'ESTADO',
          choices: [
            CauceFilterChoice(_DeviceStatusFilter.any, 'Todos los estados',
                count: countStatus(_DeviceStatusFilter.any)),
            CauceFilterChoice(_DeviceStatusFilter.activos, 'Activos',
                count: countStatus(_DeviceStatusFilter.activos)),
            CauceFilterChoice(_DeviceStatusFilter.espera, 'En espera',
                count: countStatus(_DeviceStatusFilter.espera)),
            CauceFilterChoice(
                _DeviceStatusFilter.desconectados, 'Desconectados',
                count: countStatus(_DeviceStatusFilter.desconectados)),
          ],
          selected: _statusFilter,
          onSelected: (value) {
            setState(() => _statusFilter = value);
            rebuild();
          },
        ),
        const SizedBox(height: 16),
        CauceFilterGroup<_DeviceTypeFilter>(
          title: 'TIPO',
          choices: [
            CauceFilterChoice(_DeviceTypeFilter.any, 'Todos los tipos',
                count: countType(_DeviceTypeFilter.any)),
            CauceFilterChoice(_DeviceTypeFilter.tv, 'Televisores',
                count: countType(_DeviceTypeFilter.tv)),
            CauceFilterChoice(_DeviceTypeFilter.vr, 'Visores VR',
                count: countType(_DeviceTypeFilter.vr)),
            CauceFilterChoice(_DeviceTypeFilter.tablet, 'Tablets',
                count: countType(_DeviceTypeFilter.tablet)),
            CauceFilterChoice(_DeviceTypeFilter.other, 'Otros',
                count: countType(_DeviceTypeFilter.other)),
          ],
          selected: _typeFilter,
          onSelected: (value) {
            setState(() => _typeFilter = value);
            rebuild();
          },
        ),
      ],
    );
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
              title: 'Dispositivos',
              onAvatarTap: () =>
                  Navigator.of(context).pushNamed(Routes.profile),
            ),
            Expanded(
              child: Consumer<DevicesController>(
                builder: (context, controller, _) {
                  // Pantalla de carga solo en la carga inicial (sin
                  // ningun sondeo previo): los refreshes posteriores,
                  // incluso con inventario vacio, no reemplazan la UI.
                  if (controller.status == DevicesLoadStatus.loading &&
                      controller.fetchedAt == null) {
                    return const Center(
                      child: CircularProgressIndicator(
                        color: CauceColors.peachPrimary,
                      ),
                    );
                  }
                  return Stack(
                    children: [
                      RefreshIndicator(
                        color: CauceColors.peachPrimary,
                        onRefresh: () => controller.refresh(),
                        child: Consumer<MediaLibraryController>(
                          builder: (context, library, _) =>
                              SingleChildScrollView(
                                physics: const AlwaysScrollableScrollPhysics(),
                                padding: const EdgeInsets.fromLTRB(
                                  24,
                                  16,
                                  24,
                                  140,
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (controller.isStale &&
                                        controller.devices.isNotEmpty) ...[
                                      StaleDataNotice(
                                        fetchedAt: controller.fetchedAt,
                                      ),
                                      const SizedBox(height: 12),
                                    ],
                                    if (canControlDevices(context)) ...[
                                      Consumer<RoomController>(
                                        builder: (context, room, _) =>
                                            _MasterControlCard(
                                              deviceCount:
                                                  controller.devices.length,
                                              expanded: _masterExpanded,
                                              onToggle: () {
                                                setState(
                                                  () => _masterExpanded =
                                                      !_masterExpanded,
                                                );
                                                // Al desplegar se trae el
                                                // estado de las tareas (GET).
                                                if (_masterExpanded) {
                                                  room.refreshStatus();
                                                }
                                              },
                                              onPower: _confirmRoomPower,
                                              sending: room.isBusy,
                                              status: room.status,
                                            ),
                                      ),
                                      const SizedBox(height: 16),
                                    ],
                                    CauceFilterBar(
                                      query: _query,
                                      searchHint:
                                          'Buscar por nombre, tipo, UID o IP...',
                                      onQueryChanged: (value) =>
                                          setState(() => _query = value),
                                      onOpenFilters: _openFilters,
                                      activeFilters: [
                                        if (_statusFilter !=
                                            _DeviceStatusFilter.any)
                                          CauceActiveFilter(
                                            label: switch (_statusFilter) {
                                              _DeviceStatusFilter.activos =>
                                                'Activos',
                                              _DeviceStatusFilter.espera =>
                                                'En espera',
                                              _DeviceStatusFilter
                                                    .desconectados =>
                                                'Desconectados',
                                              _DeviceStatusFilter.any => '',
                                            },
                                            onRemove: () => setState(
                                              () => _statusFilter =
                                                  _DeviceStatusFilter.any,
                                            ),
                                          ),
                                        if (_typeFilter !=
                                            _DeviceTypeFilter.any)
                                          CauceActiveFilter(
                                            label: switch (_typeFilter) {
                                              _DeviceTypeFilter.tv =>
                                                'Televisores',
                                              _DeviceTypeFilter.vr =>
                                                'Visores VR',
                                              _DeviceTypeFilter.tablet =>
                                                'Tablets',
                                              _DeviceTypeFilter.other =>
                                                'Otros',
                                              _DeviceTypeFilter.any => '',
                                            },
                                            onRemove: () => setState(
                                              () => _typeFilter =
                                                  _DeviceTypeFilter.any,
                                            ),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 16),
                                    ..._buildBody(context, controller, library),
                                  ],
                                ),
                              ),
                        ),
                      ),
                      // Mismo comportamiento que "Nuevo Medio" en la
                      // biblioteca: accion flotante, no boton estatico.
                      Positioned(
                        right: 16,
                        bottom: 16,
                        child: FloatingActionButton.extended(
                          onPressed: () => Navigator.of(
                            context,
                          ).pushNamed(Routes.deviceRegister),
                          backgroundColor: CauceColors.peachPrimaryContainer,
                          foregroundColor: Colors.white,
                          icon: const Icon(Icons.add_circle, size: 22),
                          label: const Text(
                            'Nuevo Dispositivo',
                            style: TextStyle(
                              fontFamily: CauceTheme.bodyFont,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ],
    );
  }

  List<Widget> _buildBody(
    BuildContext context,
    DevicesController controller,
    MediaLibraryController library,
  ) {
    if (controller.status == DevicesLoadStatus.error &&
        controller.devices.isEmpty) {
      return [
        _NoticeCard(
          icon: Icons.wifi_off,
          message:
              controller.errorMessage ??
              'No fue posible consultar el inventario.',
          actionLabel: 'Reintentar',
          onAction: () => controller.refresh(),
        ),
      ];
    }
    final devices = _filtered(controller.devices);
    if (controller.devices.isNotEmpty && devices.isEmpty) {
      return [
        const _NoticeCard(
          icon: Icons.search_off,
          message: 'Ningun dispositivo coincide con la busqueda o los filtros.',
        ),
      ];
    }
    if (devices.isEmpty) {
      return [
        const _NoticeCard(
          icon: Icons.devices_other,
          message:
              'Todavia no hay dispositivos registrados. Vincula el primero '
              'para verlo aqui con su estado.',
        ),
      ];
    }
    return [
      for (final device in devices) ...[
        _DeviceCard(
          device: device,
          playing: playingMedia(device, library.media),
          onAction: () => _notAvailable(context),
        ),
        const SizedBox(height: 12),
      ],
    ];
  }
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({
    required this.icon,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        children: [
          Icon(icon, size: 32, color: CauceColors.peachSecondary),
          const SizedBox(height: 10),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: CauceTheme.bodyFont,
              fontSize: 13,
              height: 1.4,
              color: CauceColors.peachOnSurfaceVariant,
            ),
          ),
          if (actionLabel != null) ...[
            const SizedBox(height: 12),
            FilledButton(
              onPressed: onAction,
              style: FilledButton.styleFrom(
                backgroundColor: CauceColors.peachPrimaryContainer,
              ),
              child: Text(actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}

class _MasterControlCard extends StatelessWidget {
  const _MasterControlCard({
    required this.deviceCount,
    required this.expanded,
    required this.onToggle,
    required this.onPower,
    required this.sending,
    required this.status,
  });

  final int deviceCount;

  /// Desplegable de sala: cerrado por defecto.
  final bool expanded;
  final VoidCallback onToggle;

  /// Dispara la confirmacion de la accion maestra correspondiente.
  final ValueChanged<RoomPowerAction> onPower;

  /// true mientras viaja el POST o corre el job maestro: ambas
  /// acciones se bloquean y muestran progreso (nada de estado
  /// optimista).
  final bool sending;

  /// Ultimo estado conocido del job maestro (en curso o terminado).
  final RoomPowerStatus? status;

  /// Subtitulo de cada accion: si hay (o hubo) un job de esa accion,
  /// su progreso o resumen; si no, la accion sobre el inventario.
  String _subtitleFor(RoomPowerAction action) {
    final job = status;
    final verb = action == RoomPowerAction.on ? 'Activar' : 'Suspender';
    if (job == null || job.action != action) {
      return '$verb $deviceCount dispositivos';
    }
    if (job.isRunning) {
      return 'Ejecutando: ${job.succeeded + job.failed} de ${job.total}';
    }
    if (job.failed > 0) {
      return 'Ultima orden: ${job.succeeded} ok, ${job.failed} fallos';
    }
    return 'Ultima orden: ${job.succeeded} de ${job.total} ok';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: CauceColors.darkTeal,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: CauceColors.darkTeal.withValues(alpha: 0.28),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        children: [
          Material(
            color: Colors.transparent,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            child: InkWell(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(16),
              ),
              onTap: onToggle,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    const Icon(Icons.bolt, size: 22, color: CauceColors.yellow),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Control Maestro de Sala',
                            style: const TextStyle(
                              fontFamily: CauceTheme.displayFont,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          Text(
                            '$deviceCount dispositivos vinculados',
                            style: TextStyle(
                              fontFamily: CauceTheme.bodyFont,
                              fontSize: 11,
                              color: CauceColors.cream.withValues(alpha: 0.9),
                            ),
                          ),
                        ],
                      ),
                    ),
                    AnimatedRotation(
                      turns: expanded ? 0 : 0.5,
                      duration: const Duration(milliseconds: 200),
                      child: Icon(
                        Icons.expand_less,
                        size: 22,
                        color: Colors.white.withValues(alpha: 0.8),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 200),
            sizeCurve: Curves.easeOut,
            crossFadeState: expanded
                ? CrossFadeState.showFirst
                : CrossFadeState.showSecond,
            firstChild: Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
                ),
              ),
              child: Column(
                children: [
                  _MasterAction(
                    color: CauceColors.teal,
                    icon: Icons.power_settings_new,
                    title: 'Encender Sala',
                    subtitle: _subtitleFor(RoomPowerAction.on),
                    busy: sending,
                    onTap: () => onPower(RoomPowerAction.on),
                  ),
                  const SizedBox(height: 12),
                  _MasterAction(
                    color: CauceColors.maroon,
                    icon: Icons.power_off,
                    title: 'Apagar Sala',
                    subtitle: _subtitleFor(RoomPowerAction.off),
                    busy: sending,
                    onTap: () => onPower(RoomPowerAction.off),
                  ),
                ],
              ),
            ),
            secondChild: const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}

class _MasterAction extends StatelessWidget {
  const _MasterAction({
    required this.color,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.busy,
    required this.onTap,
  });

  final Color color;
  final IconData icon;
  final String title;
  final String subtitle;

  /// true mientras viaja el POST /room/power: la accion no responde
  /// y el icono se reemplaza por un indicador de progreso.
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: busy ? color.withValues(alpha: 0.6) : color,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: busy ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.25),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.pin, size: 13, color: CauceColors.yellow),
                    const SizedBox(width: 4),
                    Text(
                      'PIN',
                      style: TextStyle(
                        fontFamily: CauceTheme.displayFont,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: CauceColors.yellow,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontFamily: CauceTheme.displayFont,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontFamily: CauceTheme.bodyFont,
                        fontSize: 12,
                        color: CauceColors.cream.withValues(alpha: 0.9),
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.white,
                        ),
                      )
                    : Icon(icon, size: 26, color: Colors.white),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DeviceCard extends StatelessWidget {
  const _DeviceCard({
    required this.device,
    required this.playing,
    required this.onAction,
  });

  final Device device;

  /// Medio en reproduccion resuelto contra la biblioteca; null si
  /// no reporta o la biblioteca no lo tiene.
  final Media? playing;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final offline = !device.isOnline;
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => Navigator.of(
          context,
        ).pushNamed(Routes.deviceDetail, arguments: device),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: offline
                          ? CauceColors.peachErrorContainer
                          : CauceColors.peachSurfaceContainer,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: offline
                        ? const Icon(
                            Icons.tv_off,
                            size: 26,
                            color: CauceColors.maroon,
                          )
                        : Icon(
                            device.typeIcon,
                            size: 26,
                            color: CauceColors.peachSecondary,
                          ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          device.name,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: CauceTheme.displayFont,
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: CauceColors.peachOnSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        _subtitle(offline),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  StatusChip(
                    status: device.cauceStatus,
                    label: device.statusLabel,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: offline
                      ? CauceColors.peachErrorContainer.withValues(alpha: 0.4)
                      : CauceColors.peachSurfaceContainerLow.withValues(
                          alpha: 0.7,
                        ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(
                      offline ? Icons.schedule : Icons.lan,
                      size: 16,
                      color: offline
                          ? CauceColors.maroon
                          : CauceColors.peachOnSurfaceVariant,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        offline
                            ? (device.relativeLastSeen == null
                                  ? 'Nunca se ha comunicado'
                                  : 'Ultimo latido ${device.relativeLastSeen}')
                            : (device.ipAddress ?? 'IP no reportada'),
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: CauceTheme.displayFont,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: CauceColors.peachOnSurfaceVariant,
                        ),
                      ),
                    ),
                    if (!offline) ...[
                      Text(
                        device.relativeLastSeen ?? '',
                        style: const TextStyle(
                          fontFamily: CauceTheme.displayFont,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: CauceColors.peachOnSurfaceVariant,
                        ),
                      ),
                    ] else ...[
                      InkWell(
                        onTap: onAction,
                        child: const _RoundIcon(icon: Icons.replay),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: onAction,
                        child: const _RoundIcon(icon: Icons.tune),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Linea secundaria de la tarjeta: icono del tipo de medio + nombre
  /// cuando hay reproduccion (triangulo de play rojo para video,
  /// icono de imagen/enlace para el resto); si no reporta, el tipo
  /// del inventario.
  Widget _subtitle(bool offline) {
    final color = offline
        ? CauceColors.maroon
        : CauceColors.peachOnSurfaceVariant;
    final style = TextStyle(
      fontFamily: CauceTheme.bodyFont,
      fontSize: 12,
      color: color,
      fontWeight: offline ? FontWeight.w600 : FontWeight.w400,
    );
    final media = playing;
    if (media == null) {
      return Text(
        device.subtitle,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    }
    return Row(
      children: [
        Icon(
          media.playingIcon,
          size: 15,
          color: media.isVideo ? CauceColors.error : color,
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            media.name,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
      ],
    );
  }
}

class _RoundIcon extends StatelessWidget {
  const _RoundIcon({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 4),
        ],
      ),
      child: Icon(icon, size: 16, color: CauceColors.peachSecondary),
    );
  }
}

/// Confirmacion de la orden maestra con PIN del operador.
///
/// El PIN es el freno contra pulsaciones accidentales del boton
/// maestro: el servidor lo verifica contra la cuenta y solo acepta la
/// orden (202) si coincide. Los fallos (PIN incorrecto, orden ya en
/// curso, red) quedan visibles dentro del sheet para reintentar sin
/// cerrar; con exito el sheet hace pop(true) y la pantalla publica el
/// mensaje del controlador.
class _MasterConfirmSheet extends StatefulWidget {
  const _MasterConfirmSheet({
    required this.action,
    required this.deviceCount,
  });

  final RoomPowerAction action;
  final int deviceCount;

  @override
  State<_MasterConfirmSheet> createState() => _MasterConfirmSheetState();
}

class _MasterConfirmSheetState extends State<_MasterConfirmSheet> {
  final _pinController = TextEditingController();

  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _fire() async {
    if (_sending) return;
    final pin = _pinController.text.trim();
    if (!RegExp(r'^\d{4}$').hasMatch(pin)) {
      setState(() => _error = 'Introduce tu PIN de 4 digitos.');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    final room = context.read<RoomController>();
    await room.setPower(widget.action, pin: pin);
    if (!mounted) return;
    if (room.phase == RoomPowerPhase.error) {
      setState(() {
        _sending = false;
        _error = room.message;
      });
      return;
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final isOn = widget.action == RoomPowerAction.on;
    // El teclado empuja el sheet: con isScrollControlled y este
    // padding el contenido sube y queda sobre el teclado, nunca
    // oculto bajo el. Scrollable para pantallas bajas.
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: const BoxDecoration(
                color: CauceColors.peachSurfaceContainer,
                shape: BoxShape.circle,
              ),
              child: Icon(
                isOn ? Icons.power_settings_new : Icons.power_off,
                size: 24,
                color: isOn ? CauceColors.success : CauceColors.error,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              isOn ? 'ENCENDER SALA' : 'APAGAR SALA',
              style: const TextStyle(
                fontFamily: CauceTheme.displayFont,
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: CauceColors.maroon,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${widget.deviceCount} '
              '${widget.deviceCount == 1 ? 'dispositivo' : 'dispositivos'} '
              'de la sala; tarda unos segundos.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: CauceTheme.bodyFont,
                fontSize: 13,
                height: 1.4,
                color: CauceColors.peachOnSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _pinController,
              keyboardType: TextInputType.number,
              maxLength: 4,
              obscureText: true,
              autofocus: true,
              enabled: !_sending,
              decoration: const InputDecoration(
                counterText: '',
                labelText: 'Tu PIN de autorizacion',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: const TextStyle(
                  color: CauceColors.error,
                  fontSize: 12,
                ),
              ),
            ],
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _sending ? null : _fire,
                style: FilledButton.styleFrom(
                  backgroundColor:
                      isOn ? CauceColors.success : CauceColors.error,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: const StadiumBorder(),
                ),
                child: _sending
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.white,
                        ),
                      )
                    : Text(isOn ? 'Encender sala' : 'Apagar sala'),
              ),
            ),
            const SizedBox(height: 4),
            TextButton(
              onPressed:
                  _sending ? null : () => Navigator.of(context).pop(),
              child: const Text('Cancelar'),
            ),
          ],
        ),
      ),
    );
  }
}
