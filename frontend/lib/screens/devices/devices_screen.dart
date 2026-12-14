/// Pestana Dispositivos: inventario registrado en el backend.
///
/// La lista y el estado de cada dispositivo (conectividad + estado
/// operativo) provienen de GET /api/devices a traves de
/// [DevicesController]. La busqueda (en vivo) y los filtros de estado
/// y tipo aplican en memoria. Cada tarjeta expone acciones rapidas:
/// cambio de contenido (PUT /api/devices/{uid}/assignment via el
/// selector de biblioteca) y energia (POST /api/devices/{uid}/power),
/// con el resultado reportado en snackbar y el estado real llegando
/// por el sondeo del heartbeat. El Control Maestro usa el endpoint
/// maestro POST/GET /api/room/power (ver backend/docs/room_master.md):
/// enciende/apaga todos los dispositivos del inventario verificando
/// el PIN del operador. Desplegado, el mismo card muestra la
/// programacion de encendido/apagado de la sala (GET/PUT
/// /api/room/schedule via [ScheduleController]; ver
/// backend/docs/schedules.md) con su boton de edicion.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app.dart';
import '../../controllers/devices_controller.dart';
import '../../controllers/media_library_controller.dart';
import '../../controllers/room_controller.dart';
import '../../controllers/schedule_controller.dart';
import '../../core/capabilities.dart';
import '../../core/network/api_exception.dart';
import '../../core/theme/cauce_colors.dart';
import '../../core/theme/cauce_theme.dart';
import '../../core/utils/date_labels.dart';
import '../../models/device.dart';
import '../../models/media.dart';
import '../../models/room_power.dart';
import '../../models/room_schedule.dart';
import '../../widgets/cauce_filter_bar.dart';
import '../../widgets/cauce_headers.dart';
import '../../widgets/identity_widgets.dart';
import '../../widgets/media_picker_sheet.dart';
import '../../widgets/organic_background.dart';
import '../../widgets/stale_data_notice.dart';

/// Filtro de estado operativo del inventario (misma semantica que las
/// pildoras del Inicio: [Device.isActive] / [Device.isStandby] /
/// conectividad del heartbeat).
enum _DeviceStatusFilter { any, activos, espera, desconectados }

/// Filtro por tipo de dispositivo sobre `device.type` (tipos del
/// vocabulario de registro: TV, visor VR, tablet; el resto cae en
/// "otros").
enum _DeviceTypeFilter { any, tv, vr, tablet, pc, linux, other }

bool _matchesType(String type, _DeviceTypeFilter filter) {
  final t = type.trim().toLowerCase();
  final isTv = t.contains('tv');
  final isVr = t == 'visor_vr' || t == 'vr';
  final isTablet = t.contains('tablet');
  // Raspberry Pi cuenta como Linux (mismo comportamiento en el
  // servidor): una sola pastilla cubre ambas.
  final isLinux =
      t.contains('linux') ||
      t.contains('raspberry');
  switch (filter) {
    case _DeviceTypeFilter.any:
      return true;
    case _DeviceTypeFilter.tv:
      return isTv;
    case _DeviceTypeFilter.vr:
      return isVr;
    case _DeviceTypeFilter.tablet:
      return isTablet;
    case _DeviceTypeFilter.pc:
      return t.contains('pc') || t.contains('computador');
    case _DeviceTypeFilter.linux:
      return isLinux;
    case _DeviceTypeFilter.other:
      return !isTv && !isVr && !isTablet && !isLinux;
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

  /// Uid del dispositivo con un comando de energia en vuelo: los
  /// botones de power de esa tarjeta se bloquean y muestran progreso
  /// (sin estado optimista; el estado real lo trae el sondeo).
  String? _powerBusyUid;

  /// Abre el selector de contenido compartido (el mismo sheet del
  /// detalle) para reasignar el medio de este dispositivo sin salir
  /// de la lista.
  Future<void> _changeContent(Device device) async {
    final library = context.read<MediaLibraryController>();
    // Si la biblioteca aun carga, se espera aqui; si ya esta lista,
    // no hay peticion nueva. Stale-while-revalidate: el sheet abre con
    // lo cacheado y la biblioteca se revalida en vivo.
    await library.ensureLoaded();
    if (!mounted) return;
    unawaited(library.refresh());
    final currentId = context
        .read<DevicesController>()
        .assignmentOf(device.deviceUid)
        ?.mediaId;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: CauceColors.cream,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => MediaPickerSheet(
        currentMediaId: currentId,
        thumbnails: library.thumbnails,
        isVrHeadset: device.isVrHeadset,
        onSelected: (media, displayMode) {
          Navigator.of(sheetContext).pop();
          _assign(device, media, displayMode);
        },
      ),
    );
  }

  Future<void> _assign(Device device, Media media, String? displayMode) async {
    final messenger = ScaffoldMessenger.of(context);
    final service = context.read<DevicesController>().assignmentService;
    if (service == null) return;
    try {
      await service.assignMedia(
        device.deviceUid,
        media.id,
        displayMode: displayMode,
      );
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '"${media.name}" asignado. Sincroniza cuando el dispositivo lo reporte.',
          ),
        ),
      );
    } on ApiException catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.isAuthError
                ? 'No tienes permiso para asignar contenido.'
                : e.message,
          ),
        ),
      );
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('No se pudo asignar el contenido.'),
        ),
      );
    }
  }

  /// Accion rapida de energia (POST /api/devices/{uid}/power): envia
  /// la orden sin confirmacion intermedia y reporta el resultado en el
  /// snackbar. Sin estado optimista: el cambio visible llega por el
  /// sondeo del heartbeat.
  Future<void> _sendPower(Device device, RoomPowerAction action) async {
    if (_powerBusyUid != null) return;
    final messenger = ScaffoldMessenger.of(context);
    final service = context.read<DevicesController>().service;
    final actionName = action == RoomPowerAction.on ? 'Encender' : 'Apagar';
    setState(() => _powerBusyUid = device.deviceUid);
    try {
      final result = await service.sendPowerCommand(
        device.deviceUid,
        action == RoomPowerAction.on ? 'on' : 'off',
      );
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            result.success
                ? '$actionName: ${result.detail.isEmpty ? 'comando ejecutado por ${result.method}' : result.detail}'
                : '$actionName falló (${result.method}): ${result.detail}',
          ),
        ),
      );
    } on ApiException catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text(_powerErrorMessage(e))),
      );
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('No se pudo enviar el comando al servidor.'),
        ),
      );
    } finally {
      if (mounted) setState(() => _powerBusyUid = null);
    }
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
                                                // estado de las tareas (GET)
                                                // y la programacion de sala.
                                                if (_masterExpanded) {
                                                  room.refreshStatus();
                                                  context
                                                      .read<
                                                        ScheduleController
                                                      >()
                                                      .refresh();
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
                                      // Primera linea: el estado operativo
                                      // (iconografia del Inicio); tocar
                                      // la activa quita el filtro.
                                      quickFilters: [
                                        CauceQuickFilter(
                                          icon: Icons.check_circle,
                                          label: 'Activos',
                                          selected: _statusFilter ==
                                              _DeviceStatusFilter.activos,
                                          onTap: () => setState(() {
                                            _statusFilter =
                                                _statusFilter ==
                                                        _DeviceStatusFilter
                                                            .activos
                                                    ? _DeviceStatusFilter.any
                                                    : _DeviceStatusFilter
                                                          .activos;
                                          }),
                                          iconColor: CauceColors.success,
                                          selectedColor: CauceColors.success,
                                        ),
                                        CauceQuickFilter(
                                          icon: Icons.pause_circle_filled,
                                          label: 'En espera',
                                          selected: _statusFilter ==
                                              _DeviceStatusFilter.espera,
                                          onTap: () => setState(() {
                                            _statusFilter =
                                                _statusFilter ==
                                                        _DeviceStatusFilter
                                                            .espera
                                                    ? _DeviceStatusFilter.any
                                                    : _DeviceStatusFilter
                                                          .espera;
                                          }),
                                          iconColor: CauceColors.alert,
                                          selectedColor: CauceColors.alert,
                                        ),
                                        CauceQuickFilter(
                                          icon: Icons.cancel,
                                          label: 'Desconectados',
                                          selected: _statusFilter ==
                                              _DeviceStatusFilter
                                                  .desconectados,
                                          onTap: () => setState(() {
                                            _statusFilter =
                                                _statusFilter ==
                                                        _DeviceStatusFilter
                                                            .desconectados
                                                    ? _DeviceStatusFilter.any
                                                    : _DeviceStatusFilter
                                                          .desconectados;
                                          }),
                                          iconColor: CauceColors.error,
                                          selectedColor: CauceColors.error,
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 12),
                                    // Segunda linea: tipo de dispositivo,
                                    // tambien solo iconos (el tooltip y
                                    // la semantica conservan el nombre).
                                    CauceQuickFilterRow(
                                      filters: [
                                        CauceQuickFilter(
                                          icon: Icons.tv,
                                          label: 'Televisores',
                                          selected:
                                              _typeFilter ==
                                              _DeviceTypeFilter.tv,
                                          onTap: () => setState(() {
                                            _typeFilter =
                                                _typeFilter ==
                                                        _DeviceTypeFilter.tv
                                                    ? _DeviceTypeFilter.any
                                                    : _DeviceTypeFilter.tv;
                                          }),
                                        ),
                                        CauceQuickFilter(
                                          icon: Icons.view_in_ar,
                                          label: 'Visores VR',
                                          selected:
                                              _typeFilter ==
                                              _DeviceTypeFilter.vr,
                                          onTap: () => setState(() {
                                            _typeFilter =
                                                _typeFilter ==
                                                        _DeviceTypeFilter.vr
                                                    ? _DeviceTypeFilter.any
                                                    : _DeviceTypeFilter.vr;
                                          }),
                                        ),
                                        CauceQuickFilter(
                                          icon: Icons.tablet,
                                          label: 'Tablets',
                                          selected:
                                              _typeFilter ==
                                              _DeviceTypeFilter.tablet,
                                          onTap: () => setState(() {
                                            _typeFilter =
                                                _typeFilter ==
                                                        _DeviceTypeFilter
                                                            .tablet
                                                    ? _DeviceTypeFilter.any
                                                    : _DeviceTypeFilter.tablet;
                                          }),
                                        ),
                                        CauceQuickFilter(
                                          icon: Icons.computer,
                                          label: 'PC Windows',
                                          selected:
                                              _typeFilter ==
                                              _DeviceTypeFilter.pc,
                                          onTap: () => setState(() {
                                            _typeFilter =
                                                _typeFilter ==
                                                        _DeviceTypeFilter.pc
                                                    ? _DeviceTypeFilter.any
                                                    : _DeviceTypeFilter.pc;
                                          }),
                                        ),
                                        CauceQuickFilter(
                                          icon: Icons.terminal,
                                          label: 'Linux',
                                          selected:
                                              _typeFilter ==
                                              _DeviceTypeFilter.linux,
                                          onTap: () => setState(() {
                                            _typeFilter =
                                                _typeFilter ==
                                                        _DeviceTypeFilter
                                                            .linux
                                                    ? _DeviceTypeFilter.any
                                                    : _DeviceTypeFilter.linux;
                                          }),
                                        ),
                                        CauceQuickFilter(
                                          icon: Icons.category,
                                          label: 'Otros',
                                          selected:
                                              _typeFilter ==
                                              _DeviceTypeFilter.other,
                                          onTap: () => setState(() {
                                            _typeFilter =
                                                _typeFilter ==
                                                        _DeviceTypeFilter
                                                            .other
                                                    ? _DeviceTypeFilter.any
                                                    : _DeviceTypeFilter.other;
                                          }),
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
    final devices = _filtered(controller.devices)
      ..sort(
        (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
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
          powerBusy: _powerBusyUid == device.deviceUid,
          onChangeContent: () => _changeContent(device),
          onPower: (action) => _sendPower(device, action),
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
                  const SizedBox(height: 12),
                  const _ScheduleSection(),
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

/// Visualizador de la programacion de encendido/apagado de la sala,
/// dentro del desplegable del Control Maestro.
///
/// Muestra los horarios (hora local de la sala), los dias activos y
/// las proximas ejecuciones que calculo el servidor; el boton de
/// edicion (solo con `schedules.manage`, ver [canManageSchedules])
/// abre la hoja [_ScheduleEditSheet], que crea o reemplaza la
/// programacion con un PUT. Sin historial por ahora (solo la
/// configuracion vigente).
class _ScheduleSection extends StatelessWidget {
  const _ScheduleSection();

  @override
  Widget build(BuildContext context) {
    final canManage = canManageSchedules(context);
    return Consumer<ScheduleController>(
      builder: (context, controller, _) {
        final schedule = controller.schedule;
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.schedule,
                    size: 18,
                    color: CauceColors.yellow,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Programación de sala',
                      style: const TextStyle(
                        fontFamily: CauceTheme.displayFont,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  if (schedule != null && !schedule.enabled) _pauseChip(),
                ],
              ),
              const SizedBox(height: 4),
              switch (controller.status) {
                // Colapsado el card vive oculto en el arbol: nada de
                // spinners animandose en vacio; el contenido llega al
                // desplegar (refresh) o tras guardar.
                ScheduleStatus.idle => const SizedBox.shrink(),
                ScheduleStatus.loading => const Padding(
                  padding: EdgeInsets.symmetric(vertical: 14),
                  child: Center(
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
                ScheduleStatus.error => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    controller.error ?? 'No se pudo cargar la programación.',
                    style: TextStyle(
                      fontFamily: CauceTheme.bodyFont,
                      fontSize: 12,
                      height: 1.4,
                      color: CauceColors.cream.withValues(alpha: 0.85),
                    ),
                  ),
                ),
                ScheduleStatus.notConfigured => _notConfiguredBody(
                  canManage,
                ),
                ScheduleStatus.loaded => _scheduleBody(schedule!, canManage),
              },
            ],
          ),
        );
      },
    );
  }

  Widget _pauseChip() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: CauceColors.yellow.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(999),
      ),
      child: const Text(
        'En pausa',
        style: TextStyle(
          fontFamily: CauceTheme.bodyFont,
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: CauceColors.yellow,
        ),
      ),
    );
  }

  Widget _notConfiguredBody(bool canManage) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Sin horario programado. La sala se enciende y apaga por '
          'orden maestra.',
          style: TextStyle(
            fontFamily: CauceTheme.bodyFont,
            fontSize: 12,
            height: 1.4,
            color: CauceColors.cream.withValues(alpha: 0.85),
          ),
        ),
        if (canManage) ...[
          const SizedBox(height: 6),
          _editButton(null),
        ],
      ],
    );
  }

  Widget _scheduleBody(RoomSchedule schedule, bool canManage) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ScheduleRow(
          icon: Icons.power_settings_new,
          label: 'Encender',
          value: schedule.onTime,
        ),
        _ScheduleRow(
          icon: Icons.power_off,
          label: 'Apagar',
          value: schedule.offTime,
        ),
        _ScheduleRow(
          icon: Icons.event_repeat,
          label: 'Días',
          value: schedule.daysLabel,
        ),
        if (schedule.enabled) ...[
          if (schedule.nextOnAt != null)
            _ScheduleRow(
              icon: Icons.outlined_flag,
              label: 'Próx. encendido',
              value: shortLocalInstant(schedule.nextOnAt!),
            ),
          if (schedule.nextOffAt != null)
            _ScheduleRow(
              icon: Icons.bedtime,
              label: 'Próx. apagado',
              value: shortLocalInstant(schedule.nextOffAt!),
            ),
        ] else
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              'En pausa: el servidor no ejecuta este horario.',
              style: TextStyle(
                fontFamily: CauceTheme.bodyFont,
                fontSize: 12,
                height: 1.4,
                color: CauceColors.yellow.withValues(alpha: 0.9),
              ),
            ),
          ),
        if (canManage) ...[
          const SizedBox(height: 6),
          _editButton(schedule),
        ],
      ],
    );
  }

  Widget _editButton(RoomSchedule? schedule) {
    return Builder(
      builder: (context) {
        return SizedBox(
          width: double.infinity,
          child: TextButton.icon(
            onPressed: () => _editRoomSchedule(context, current: schedule),
            icon: const Icon(Icons.edit, size: 16, color: CauceColors.yellow),
            label: Text(
              schedule == null
                  ? 'Programar encendido y apagado'
                  : 'Editar programación',
            ),
            style: TextButton.styleFrom(
              foregroundColor: CauceColors.yellow,
              padding: const EdgeInsets.symmetric(vertical: 8),
              shape: const StadiumBorder(),
            ),
          ),
        );
      },
    );
  }
}

/// Fila compacta del visualizador: etiqueta a la izquierda, valor a
/// la derecha (horarios en hora local de la sala, proximas
/// ejecuciones convertidas a la hora del dispositivo).
class _ScheduleRow extends StatelessWidget {
  const _ScheduleRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Icon(icon, size: 15, color: CauceColors.cream.withValues(alpha: 0.75)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontFamily: CauceTheme.bodyFont,
                fontSize: 12,
                color: CauceColors.cream.withValues(alpha: 0.85),
              ),
            ),
          ),
          Text(
            value,
            style: const TextStyle(
              fontFamily: CauceTheme.displayFont,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _editRoomSchedule(
  BuildContext context, {
  RoomSchedule? current,
}) {
  return showModalBottomSheet<void>(
    context: context,
    // Con el teclado abierto la hoja sube sobre el (viewInsets).
    isScrollControlled: true,
    backgroundColor: CauceColors.cream,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => _ScheduleEditSheet(current: current),
  );
}

/// Hoja de edicion de la programacion de sala: horas de encendido y
/// apagado, dias activos y el interruptor de activa/pausa.
///
/// Crea (PUT con la fila inexistente) o reemplaza la programacion
/// unica; el servidor recalcula las proximas ejecuciones desde ahora.
/// Las validaciones locales (formato HH:MM, horas distintas, un dia
/// minimo) evitan un viaje inutil; los fallos del servidor (400/403/
/// red) quedan dentro de la hoja para corregir sin cerrar.
class _ScheduleEditSheet extends StatefulWidget {
  const _ScheduleEditSheet({this.current});

  /// Programacion vigente con la que prellenar; null cuando la sala
  /// aun no tiene horario (alta desde cero).
  final RoomSchedule? current;

  @override
  State<_ScheduleEditSheet> createState() => _ScheduleEditSheetState();
}

class _ScheduleEditSheetState extends State<_ScheduleEditSheet> {
  late final TextEditingController _onTime;
  late final TextEditingController _offTime;

  // Por defecto lunes a viernes (el horario tipico de la sala);
  // al editar, los dias y el interruptor vigentes.
  late final Set<int> _weekdays;
  late bool _enabled;

  bool _sending = false;
  String? _error;

  static final _hhmm = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');

  @override
  void initState() {
    super.initState();
    final current = widget.current;
    _onTime = TextEditingController(text: current?.onTime ?? '');
    _offTime = TextEditingController(text: current?.offTime ?? '');
    _weekdays = current == null ? {0, 1, 2, 3, 4} : {...current.weekdays};
    _enabled = current?.enabled ?? true;
  }

  @override
  void dispose() {
    _onTime.dispose();
    _offTime.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_sending) return;
    final onTime = _onTime.text.trim();
    final offTime = _offTime.text.trim();
    if (!_hhmm.hasMatch(onTime) || !_hhmm.hasMatch(offTime)) {
      setState(() => _error = 'Escribe las horas en formato HH:MM, p. ej. 08:00.');
      return;
    }
    if (onTime == offTime) {
      setState(
        () => _error = 'El encendido y el apagado no pueden ser a la misma hora.',
      );
      return;
    }
    if (_weekdays.isEmpty) {
      setState(() => _error = 'Selecciona al menos un día.');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    final controller = context.read<ScheduleController>();
    final ok = await controller.save(
      RoomScheduleInput(
        onTime: onTime,
        offTime: offTime,
        weekdays: _weekdays.toList()..sort(),
        enabled: _enabled,
      ),
    );
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _sending = false;
      _error = controller.error;
    });
  }

  @override
  Widget build(BuildContext context) {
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
              child: const Icon(
                Icons.schedule,
                size: 24,
                color: CauceColors.peachPrimary,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'PROGRAMACIÓN DE SALA',
              style: TextStyle(
                fontFamily: CauceTheme.displayFont,
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: CauceColors.maroon,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'La sala se enciende y se apaga sola en estos horarios '
              '(hora local de la sala).',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: CauceTheme.bodyFont,
                fontSize: 13,
                height: 1.4,
                color: CauceColors.peachOnSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _onTime,
              enabled: !_sending,
              keyboardType: TextInputType.datetime,
              decoration: const InputDecoration(
                labelText: 'Encender a las (HH:MM)',
                hintText: '08:00',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _offTime,
              enabled: !_sending,
              keyboardType: TextInputType.datetime,
              decoration: const InputDecoration(
                labelText: 'Apagar a las (HH:MM)',
                hintText: '17:00',
              ),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Días',
                style: TextStyle(
                  fontFamily: CauceTheme.displayFont,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: CauceColors.peachOnSurface,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var day = 0; day < 7; day++)
                  _DayChip(
                    letter: RoomSchedule.dayLetters[day],
                    selected: _weekdays.contains(day),
                    onTap: _sending
                        ? null
                        : () => setState(() {
                            if (!_weekdays.add(day)) {
                              _weekdays.remove(day);
                            }
                          }),
                  ),
              ],
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _enabled,
              onChanged: _sending
                  ? null
                  : (value) => setState(() => _enabled = value),
              activeThumbColor: CauceColors.teal,
              title: const Text(
                'Programación activa',
                style: TextStyle(
                  fontFamily: CauceTheme.bodyFont,
                  fontSize: 14,
                  color: CauceColors.peachOnSurface,
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 4),
              Text(
                _error!,
                style: const TextStyle(color: CauceColors.error, fontSize: 12),
              ),
            ],
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _sending ? null : _save,
                style: FilledButton.styleFrom(
                  backgroundColor: CauceColors.darkTeal,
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
                    : const Text('Guardar programación'),
              ),
            ),
            const SizedBox(height: 4),
            TextButton(
              onPressed: _sending ? null : () => Navigator.of(context).pop(),
              child: const Text('Cancelar'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Pastilla de dia de la semana (L M X J V S D) de la hoja de
/// edicion: seleccionada en teal, inactiva con contorno.
class _DayChip extends StatelessWidget {
  const _DayChip({
    required this.letter,
    required this.selected,
    required this.onTap,
  });

  final String letter;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? CauceColors.darkTeal : Colors.transparent,
          border: Border.all(
            color: selected
                ? CauceColors.darkTeal
                : CauceColors.peachOnSurfaceVariant.withValues(alpha: 0.5),
          ),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          letter,
          style: TextStyle(
            fontFamily: CauceTheme.displayFont,
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: selected
                ? Colors.white
                : CauceColors.peachOnSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _DeviceCard extends StatefulWidget {
  const _DeviceCard({
    required this.device,
    required this.playing,
    required this.powerBusy,
    required this.onChangeContent,
    required this.onPower,
  });

  final Device device;

  /// Medio en reproduccion resuelto contra la biblioteca; null si
  /// no reporta o la biblioteca no lo tiene.
  final Media? playing;

  /// true mientras viaja el POST /power de este dispositivo: la
  /// tarjeta muestra progreso en sus botones y los bloquea.
  final bool powerBusy;

  /// Abre el selector de contenido para reasignar el medio.
  final VoidCallback onChangeContent;

  /// Dispara la orden de energia ('on' | 'off') del dispositivo.
  final ValueChanged<RoomPowerAction> onPower;

  @override
  State<_DeviceCard> createState() => _DeviceCardState();
}

class _DeviceCardState extends State<_DeviceCard> {
  /// Acciones rapidas plegadas: la tarjeta muestra solo identidad,
  /// contenido y estado; la flechita bajo el icono de estado despliega
  /// la parte inferior con los botones (cambiar contenido / encender /
  /// apagar).
  bool _actionsExpanded = false;

  @override
  Widget build(BuildContext context) {
    final device = widget.device;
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
                      color: device.cauceStatus == CauceStatus.offline
                          ? CauceColors.peachErrorContainer
                          : CauceColors.peachSurfaceContainer,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: device.cauceStatus == CauceStatus.offline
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
                        _subtitle(),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    children: [
                      _StatusIcon(status: device.cauceStatus),
                      const SizedBox(height: 4),
                      _ExpandCaret(
                        expanded: _actionsExpanded,
                        onTap: () => setState(
                          () => _actionsExpanded = !_actionsExpanded,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              // Parte inferior desplegable: los datos de conexion viven
              // en el detalle; aqui solo las acciones rapidas.
              AnimatedCrossFade(
                duration: const Duration(milliseconds: 200),
                sizeCurve: Curves.easeOut,
                crossFadeState: _actionsExpanded
                    ? CrossFadeState.showFirst
                    : CrossFadeState.showSecond,
                firstChild: Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: _QuickAction(
                          icon: Icons.playlist_play,
                          label: 'Cambiar contenido',
                          onTap: widget.onChangeContent,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _QuickAction(
                          icon: Icons.power_settings_new,
                          label: 'Encender',
                          onTap: widget.powerBusy
                              ? null
                              : () => widget.onPower(RoomPowerAction.on),
                          busy: widget.powerBusy,
                          activeColor: CauceColors.success,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _QuickAction(
                          icon: Icons.power_off,
                          label: 'Apagar',
                          onTap: widget.powerBusy
                              ? null
                              : () => widget.onPower(RoomPowerAction.off),
                          busy: widget.powerBusy,
                          activeColor: CauceColors.error,
                        ),
                      ),
                    ],
                  ),
                ),
                secondChild: const SizedBox(width: double.infinity),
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
  Widget _subtitle() {
    final color = CauceColors.peachOnSurfaceVariant;
    final style = TextStyle(
      fontFamily: CauceTheme.bodyFont,
      fontSize: 12,
      color: color,
    );
    final media = widget.playing;
    if (media == null) {
      return Text(
        widget.device.subtitle,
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

/// Flechita desplegable de las acciones rapidas: chevron bajo el
/// icono de estado; apunta hacia abajo plegado y gira al expandir.
class _ExpandCaret extends StatelessWidget {
  const _ExpandCaret({required this.expanded, required this.onTap});

  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Acciones rapidas',
      child: Tooltip(
        message: 'Acciones rapidas',
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 28,
            height: 20,
            child: AnimatedRotation(
              turns: expanded ? 0.5 : 0,
              duration: const Duration(milliseconds: 200),
              child: Icon(
                Icons.expand_more,
                size: 18,
                color: CauceColors.peachOnSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Mensaje de snackbar para el fallo de un comando de energia
/// (POST /api/devices/{uid}/power): el 403 del servidor es la red de
/// seguridad; 409 y 504 describen por que no se ejecuto.
String _powerErrorMessage(ApiException e) {
  if (e.statusCode == 409) {
    return 'Este tipo de dispositivo usa el canal WebSocket y no tiene canal en vivo; conectalo primero.';
  }
  if (e.statusCode == 504) {
    return 'El comando tardo demasiado; revisa que el dispositivo este en la red.';
  }
  if (e.isAuthError) {
    return 'No tienes permiso para controlar este dispositivo.';
  }
  return e.message;
}

/// Icono de estado operativo, con la misma iconografia que las
/// pastillas metricas del Inicio (check = activo, pausa = en espera,
/// cancel = desconectado): sin pastilla, la tarjeta gana ancho para
/// nombre y contenido. La etiqueta queda para lectores de pantalla.
class _StatusIcon extends StatelessWidget {
  const _StatusIcon({required this.status});

  final CauceStatus status;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (status) {
      CauceStatus.active => (Icons.check_circle, CauceColors.success),
      CauceStatus.alert => (Icons.pause_circle_filled, CauceColors.alert),
      CauceStatus.offline => (Icons.cancel, CauceColors.error),
      CauceStatus.online => (Icons.check_circle, CauceColors.teal),
    };
    return Semantics(
      label: 'Estado: ${switch (status) {
        CauceStatus.active => 'Activo',
        CauceStatus.alert => 'En espera',
        CauceStatus.offline => 'Desconectado',
        CauceStatus.online => 'Activo',
      }}',
      child: Tooltip(
        message: switch (status) {
          CauceStatus.active => 'Activo',
          CauceStatus.alert => 'En espera',
          CauceStatus.offline => 'Desconectado',
          CauceStatus.online => 'Activo',
        },
        child: Icon(icon, size: 26, color: color),
      ),
    );
  }
}

/// Boton compacto de accion rapida: icono arriba y etiqueta abajo,
/// misma estructura que las metricas del Inicio. [busy] bloquea el
/// boton y muestra progreso en el icono (comando en vuelo).
class _QuickAction extends StatelessWidget {
  const _QuickAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.busy = false,
    this.activeColor,
  });

  final IconData icon;

  /// Tooltip y etiqueta de accesibilidad (solo icono visible, para
  /// mantener baja la tarjeta).
  final String label;
  final VoidCallback? onTap;

  /// Color de acento para acciones de energia (verde encender, rojo
  /// apagar); null para el tono neutro del tema.
  final Color? activeColor;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final accent = activeColor ?? CauceColors.peachSecondary;
    return Semantics(
      button: true,
      label: label,
      child: Tooltip(
        message: label,
        child: Material(
          color: CauceColors.peachSurfaceContainerLow.withValues(alpha: 0.7),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: 40,
              height: 40,
              child: busy
                  ? const Padding(
                      padding: EdgeInsets.all(9),
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        color: CauceColors.peachSecondary,
                      ),
                    )
                  : Icon(icon, size: 22, color: accent),
            ),
          ),
        ),
      ),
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
