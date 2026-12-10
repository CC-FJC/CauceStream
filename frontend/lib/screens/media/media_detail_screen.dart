/// Detalle de medio con metadatos reales del servidor.
///
/// La vista previa de imagenes usa el mismo caché de disco que el
/// listado (`ThumbnailService`, clave `id + updated_at`): baja el
/// binario por `GET /api/media/{id}/file` con Authorization, guarda
/// una copia re-escalada a resolucion de vista previa y nunca crece
/// sin limite. Para video y url no hay reproductor en esta fase: se
/// muestran los metadatos reales (el video solo con su metadata
/// completa; el servidor no genera miniaturas de video) y, en los
/// enlaces, la direccion copiable. La eliminacion requiere
/// `content.manage`.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../controllers/devices_controller.dart';
import '../../controllers/media_library_controller.dart';
import '../../core/capabilities.dart';
import '../../core/network/api_exception.dart';
import '../../core/theme/cauce_colors.dart';
import '../../core/theme/cauce_theme.dart';
import '../../core/utils/date_labels.dart';
import '../../models/assignment.dart';
import '../../models/device.dart';
import '../../models/media.dart';
import '../../services/assignment_service.dart';
import '../../services/thumbnail_service.dart';
import '../../widgets/cauce_headers.dart';
import '../../widgets/delete_section.dart';
import '../../widgets/organic_background.dart';

class MediaDetailScreen extends StatefulWidget {
  const MediaDetailScreen({super.key, required this.media});

  /// Medio del inventario recibido desde la biblioteca.
  final Media media;

  @override
  State<MediaDetailScreen> createState() => _MediaDetailScreenState();
}

class _MediaDetailScreenState extends State<MediaDetailScreen> {
  Future<Uint8List?>? _preview;

  /// Medio editado desde esta vista (respuesta del PATCH): manda
  /// sobre el snapshot recibido por argumento hasta que la
  /// biblioteca compartida se refresque.
  Media? _localMedia;

  Media get _current => _localMedia ?? widget.media;

  @override
  void initState() {
    super.initState();
    if (widget.media.isImage) {
      // Vista previa a resolucion de detalle con el mismo caché de
      // disco del listado (invalidada por updated_at).
      _preview = context.read<MediaLibraryController>().thumbnails.thumbnail(
        widget.media,
        size: ThumbnailSize.detail,
      );
    }
  }

  /// Edicion de metadatos (PATCH /api/media/{id}): nombre siempre;
  /// direccion solo para enlaces. El dialogo devuelve el medio
  /// actualizado; aqui se adopta y se revalida la biblioteca para
  /// que la lista refleje el nombre nuevo.
  Future<void> _openEditDialog() async {
    final edited = await showDialog<Media>(
      context: context,
      builder: (_) => _EditMediaDialog(media: _current),
    );
    if (edited == null || !mounted) return;
    setState(() {
      _localMedia = edited;
      // La clave del caché incluye updated_at: la vista previa se
      // rearma con el medio actualizado.
      if (edited.isImage) {
        _preview = context
            .read<MediaLibraryController>()
            .thumbnails
            .thumbnail(edited, size: ThumbnailSize.detail);
      }
    });
    unawaited(context.read<MediaLibraryController>().refresh());
  }

  Future<void> _confirmDelete() async {
    final media = widget.media;
    final confirmed = await showDeleteConfirmation(
      context: context,
      title: 'Eliminar medio',
      message: 'Se eliminara "${media.name}" del servidor de la sala. Esta '
          'accion no se puede deshacer.',
    );
    if (!confirmed || !mounted) return;

    final controller = context.read<MediaLibraryController>();
    final ok = await controller.remove(media);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (ok) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('"${media.name}" eliminado de la biblioteca.'),
          backgroundColor: CauceColors.teal,
        ),
      );
      Navigator.of(context).pop();
    } else {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            controller.errorMessage ?? 'El servidor rechazo la eliminacion.',
          ),
          backgroundColor: CauceColors.error,
        ),
      );
    }
  }

  Future<void> _copyUrl(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Enlace copiado al portapapeles.'),
        backgroundColor: CauceColors.darkTeal,
      ),
    );
  }

  /// Abre el selector de dispositivos para asignar este medio.
  /// Refresco puntual del inventario y las asignaciones al abrir:
  /// garantiza el estado de "ya asignado" y del canal WS.
  Future<void> _openAssignSheet() async {
    final devices = context.read<DevicesController>();
    await devices.refresh();
    if (!mounted) return;
    final service = devices.assignmentService;
    if (service == null) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: CauceColors.cream,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => _AssignSheet(
        media: widget.media,
        devices: devices.devices,
        assignments: devices.assignments,
        service: service,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = _current;
    final canManage = canManageContent(context);
    return Scaffold(
      backgroundColor: CauceColors.creamSurface,
      body: Stack(
        children: [
          const OrganicBackground(baseColor: CauceColors.creamSurface),
          Column(
            children: [
              StackHeader(
                title: 'Detalle de\nMedio',
                showLogo: false,
                titleFontSize: 16,
                onAvatarTap: () => Navigator.of(context).pushNamed('/profile'),
                backgroundColor: CauceColors.creamSurface,
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    12,
                    16,
                    32 + MediaQuery.paddingOf(context).bottom,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _PreviewCard(media: media, preview: _preview),
                      const SizedBox(height: 16),
                      _MetadataCard(
                        media: media,
                        onCopyUrl: _copyUrl,
                        onEdit: canManage ? _openEditDialog : null,
                      ),
                      if (canManage) ...[
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _openAssignSheet,
                          style: FilledButton.styleFrom(
                            backgroundColor: CauceColors.creamPrimary,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: const StadiumBorder(),
                          ),
                          icon: const Icon(Icons.devices, size: 18),
                          label: const Text('Asignar a Dispositivos'),
                        ),
                      ],
                      if (canManage) ...[
                        const SizedBox(height: 16),
                        DeleteSection(
                          warning:
                              'Se eliminara "${media.name}" del servidor de '
                              'la sala. Esta accion no se puede deshacer.',
                          buttonLabel: 'Eliminar Medio del Circuito de Sala',
                          onDelete: _confirmDelete,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PreviewCard extends StatelessWidget {
  const _PreviewCard({required this.media, required this.preview});

  final Media media;
  final Future<Uint8List?>? preview;

  @override
  Widget build(BuildContext context) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: CauceColors.creamSurfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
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
          AspectRatio(
            aspectRatio: 16 / 9,
            child: media.isImage && preview != null
                ? FutureBuilder<Uint8List?>(
                    future: preview,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const Center(
                          child: CircularProgressIndicator(
                            color: CauceColors.creamPrimary,
                          ),
                        );
                      }
                      final bytes = snapshot.data;
                      if (bytes == null) {
                        // Red caida, imagen ilegible o disco sin
                        // espacio: la metadata real sigue visible.
                        return const _PreviewError(
                          message:
                              'No fue posible cargar la vista previa '
                              'desde el servidor.',
                        );
                      }
                      return Image.memory(
                        bytes,
                        fit: BoxFit.cover,
                        width: double.infinity,
                        height: double.infinity,
                        errorBuilder: (_, _, _) =>
                            const _PreviewError(message: 'Imagen ilegible'),
                      );
                    },
                  )
                : _TypePreview(media: media),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    media.name,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: CauceTheme.displayFont,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: CauceColors.creamOnSurface,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: CauceColors.creamSecondaryFixed,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    media.typeLabel.toUpperCase(),
                    style: const TextStyle(
                      fontFamily: CauceTheme.bodyFont,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: CauceColors.creamOnSecondaryFixed,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TypePreview extends StatelessWidget {
  const _TypePreview({required this.media});

  final Media media;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.lerp(CauceColors.darkTeal, CauceColors.orange, 0.35)!,
            CauceColors.darkTeal,
          ],
        ),
      ),
      child: Center(
        // FittedBox: en cajas 16:9 cortas (pantallas pequenas o
        // escala de texto grande) el contenido se encoge en lugar de
        // desbordar por abajo.
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 240),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  media.typeIcon,
                  size: 48,
                  color: CauceColors.cream.withValues(alpha: 0.9),
                ),
                const SizedBox(height: 8),
                Text(
                  media.isVideo
                      ? 'El servidor no genera miniaturas de video'
                      : 'Enlace externo registrado',
                  style: TextStyle(
                    fontFamily: CauceTheme.bodyFont,
                    fontSize: 12,
                    color: CauceColors.cream.withValues(alpha: 0.8),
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

class _PreviewError extends StatelessWidget {
  const _PreviewError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: CauceColors.creamSurfaceContainerHigh,
      child: Center(
        // Mismo FittedBox que _TypePreview: sin overflow en cajas
        // 16:9 cortas.
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 240),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.broken_image_outlined,
                  size: 40,
                  color: CauceColors.creamSecondary,
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text(
                    message,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: CauceTheme.bodyFont,
                      fontSize: 11,
                      color: CauceColors.creamOnSurfaceVariant,
                    ),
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

class _MetadataCard extends StatelessWidget {
  const _MetadataCard({required this.media, required this.onCopyUrl, this.onEdit});

  final Media media;
  final ValueChanged<String> onCopyUrl;

  /// Edicion de nombre (y direccion para enlaces): null la oculta
  /// (`content.manage`); el 403 del servidor es la red de seguridad.
  final VoidCallback? onEdit;

  String _formatDate(DateTime date) {
    final local = date.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${shortLocalDate(date)} ${two(local.hour)}:'
        '${two(local.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final rows = <(String, String)>[
      ('Tipo', media.typeLabel),
      if (media.mimeType != null) ('Formato (MIME)', media.mimeType!),
      if (media.readableSize != null) ('Tamano', media.readableSize!),
      ('Creado', _formatDate(media.createdAt)),
      ('Actualizado', _formatDate(media.updatedAt)),
    ];
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: CauceColors.creamSurfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 4),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.tune, size: 20, color: CauceColors.creamSecondary),
              const SizedBox(width: 6),
              const Text(
                'Metadatos',
                style: TextStyle(
                  fontFamily: CauceTheme.displayFont,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: CauceColors.creamOnSurface,
                ),
              ),
              const Spacer(),
              if (onEdit != null)
                IconButton(
                  tooltip: 'Editar nombre y enlace',
                  icon: const Icon(Icons.edit, size: 18),
                  color: CauceColors.teal,
                  onPressed: onEdit,
                ),
            ],
          ),
          const SizedBox(height: 12),
          for (final (label, value) in rows) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 120,
                    child: Text(
                      label.toUpperCase(),
                      style: const TextStyle(
                        fontFamily: CauceTheme.bodyFont,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.4,
                        color: CauceColors.creamOnSurfaceVariant,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      value,
                      style: const TextStyle(
                        fontFamily: CauceTheme.bodyFont,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: CauceColors.creamOnSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (media.isUrl && media.externalUrl != null) ...[
            const SizedBox(height: 4),
            const Text(
              'ENLACE REGISTRADO',
              style: TextStyle(
                fontFamily: CauceTheme.bodyFont,
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.4,
                color: CauceColors.creamOnSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      media.externalUrl!,
                      style: const TextStyle(
                        fontFamily: CauceTheme.bodyFont,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Copiar enlace',
                    onPressed: () => onCopyUrl(media.externalUrl!),
                    icon: const Icon(
                      Icons.copy,
                      size: 18,
                      color: CauceColors.creamSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Selector de dispositivos para asignar un medio a varios equipos.
///
/// Sin endpoint bulk: los PUT viajan en secuencia y el lote nunca se
/// aborta por un fallo individual (marca por fila con el motivo
/// corto). Los dispositivos que ya tienen este medio asignado se
/// muestran "Ya asignado" y no son seleccionables (reasignar el
/// mismo medio solo incrementaria la revision). El estado de
/// sincronizacion sigue siendo del polling: este flujo solo confirma
/// que la asignacion quedo registrada.
class _AssignSheet extends StatefulWidget {
  const _AssignSheet({
    required this.media,
    required this.devices,
    required this.assignments,
    required this.service,
  });

  final Media media;
  final List<Device> devices;
  final List<Assignment> assignments;
  final AssignmentService service;

  @override
  State<_AssignSheet> createState() => _AssignSheetState();
}

class _AssignSheetState extends State<_AssignSheet> {
  /// Uids seleccionados (orden de insercion = orden de ejecucion).
  final Set<String> _selected = {};

  /// Motivo corto de fallo por uid; ausente = asignado.
  final Map<String, String> _errors = {};

  /// Asignados OK pero sin canal de comandos en el momento del PUT
  /// (delivered == false): registrados; cada dispositivo los aplicara
  /// por playback.sync al reconectarse.
  final Set<String> _notDelivered = {};

  bool _running = false;
  int _processed = 0;
  int _ok = 0;

  /// Superficie de reproduccion para medios `url`: 'webview' | 'external'.
  /// Solo relevante (y solo visible) cuando el medio es un enlace; el
  /// resto de tipos viaja siempre en 'webview' (el backend lo valida).
  String _displayMode = 'webview';

  Assignment? _assignmentOf(String deviceUid) {
    for (final a in widget.assignments) {
      if (a.deviceUid == deviceUid) return a;
    }
    return null;
  }

  Future<void> _run() async {
    if (_running || _selected.isEmpty) return;
    final uids = _selected.toList();
    setState(() {
      _running = true;
      _errors.clear();
      _notDelivered.clear();
      _processed = 0;
      _ok = 0;
    });
    for (final uid in uids) {
      try {
        final assignment = await widget.service.assignMedia(
          uid,
          widget.media.id,
          displayMode: widget.media.isUrl ? _displayMode : null,
        );
        _ok++;
        if (assignment.delivered == false) {
          _notDelivered.add(uid);
        }
      } on ApiException catch (e) {
        _errors[uid] = e.isAuthError
            ? 'Sin permiso'
            : e.statusCode == 404
            ? 'No encontrado'
            : e.message;
      } catch (_) {
        _errors[uid] = 'Error de red';
      }
      if (mounted) setState(() => _processed = _processed + 1);
    }
    if (mounted) setState(() => _running = false);
  }

  @override
  Widget build(BuildContext context) {
    final uids = _selected.toList();
    final total = uids.length;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        16 + MediaQuery.paddingOf(context).bottom,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'ASIGNAR A DISPOSITIVOS',
              style: const TextStyle(
                fontFamily: CauceTheme.displayFont,
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: CauceColors.maroon,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '"${widget.media.name}". El contenido sincroniza cuando cada '
              'dispositivo lo reporte.',
              style: const TextStyle(
                fontFamily: CauceTheme.bodyFont,
                fontSize: 12,
                height: 1.4,
                color: CauceColors.creamOnSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            if (widget.media.isUrl)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'REPRODUCIR EN',
                    style: TextStyle(
                      fontFamily: CauceTheme.bodyFont,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.4,
                      color: CauceColors.creamOnSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: _SurfaceChip(
                          label: 'Navegador Sencillo',
                          icon: Icons.web_outlined,
                          selected: _displayMode == 'webview',
                          onTap: _running
                              ? null
                              : () => setState(() => _displayMode = 'webview'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _SurfaceChip(
                          label: 'Chrome',
                          icon: Icons.open_in_new,
                          selected: _displayMode == 'external',
                          onTap: _running
                              ? null
                              : () =>
                                  setState(() => _displayMode = 'external'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _displayMode == 'external'
                        ? 'La web abre en Chrome a pantalla completa sobre el '
                            'kiosk (para AR con camara). El dispositivo sigue '
                            'en linea; cambiar de contenido cierra la web.'
                        : 'La web se muestra en el Navegador Sencillo del '
                            'cliente. Si la experiencia no corre ahi (p. ej. AR '
                            'con camara), reasigna en "Chrome".',
                    style: const TextStyle(
                      fontFamily: CauceTheme.bodyFont,
                      fontSize: 11,
                      height: 1.4,
                      color: CauceColors.creamOnSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
              ),
            if (widget.devices.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  'No hay dispositivos registrados en el inventario.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: CauceTheme.bodyFont,
                    fontSize: 13,
                    color: CauceColors.creamOnSurfaceVariant,
                  ),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: widget.devices.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final device = widget.devices[index];
                    final assignment = _assignmentOf(device.deviceUid);
                    final alreadyAssigned =
                        assignment?.mediaId == widget.media.id;
                    final isSelected = _selected.contains(device.deviceUid);
                    final order = uids.indexOf(device.deviceUid);
                    final error = _errors[device.deviceUid];
                    final processedRow =
                        isSelected && order >= 0 && order < _processed;
                    return _DeviceAssignRow(
                      device: device,
                      currentMediaName: assignment?.mediaName,
                      alreadyAssigned: alreadyAssigned,
                      isSelected: isSelected,
                      isCurrent: _running && order == _processed,
                      result: error != null
                          ? _RowResult.error
                          : processedRow
                          ? _RowResult.ok
                          : null,
                      errorReason: error,
                      enabled: !_running && !alreadyAssigned,
                      onToggle: () => setState(() {
                        if (isSelected) {
                          _selected.remove(device.deviceUid);
                        } else {
                          _selected.add(device.deviceUid);
                        }
                      }),
                    );
                  },
                ),
              ),
            const SizedBox(height: 12),
            if (_running)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LinearProgressIndicator(
                    value: total == 0 ? null : _processed / total,
                    color: CauceColors.creamPrimary,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Asignando $_processed de $total...',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontFamily: CauceTheme.bodyFont,
                      fontSize: 12,
                      color: CauceColors.creamOnSurfaceVariant,
                    ),
                  ),
                ],
              )
            else if (_processed > 0)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Asignado a $_ok de $total dispositivos.'
                    '${_notDelivered.isEmpty ? '' : ' ${_notDelivered.length} sin canal de comandos: se aplicaran al reconectarse.'}',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: CauceTheme.displayFont,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: _ok == total
                          ? CauceColors.creamSecondary
                          : CauceColors.error,
                    ),
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: FilledButton.styleFrom(
                      backgroundColor: CauceColors.darkTeal,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: const StadiumBorder(),
                    ),
                    child: const Text('Cerrar'),
                  ),
                ],
              )
            else
              FilledButton.icon(
                onPressed: _selected.isEmpty ? null : _run,
                style: FilledButton.styleFrom(
                  backgroundColor: CauceColors.creamPrimary,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: const StadiumBorder(),
                ),
                icon: const Icon(Icons.playlist_add_check, size: 18),
                label: Text(
                  _selected.isEmpty
                      ? 'Selecciona dispositivos'
                      : 'Asignar a ${_selected.length} '
                            '${_selected.length == 1 ? 'dispositivo' : 'dispositivos'}',
                ),
              ),
          ],
        ),
      ),
    );
  }
}

enum _RowResult { ok, error }

/// Fila de dispositivo del selector: checkbox, nombre, indicador del
/// canal WS y el contenido asignado hoy (cruce con las asignaciones
/// vigentes del servidor).
class _DeviceAssignRow extends StatelessWidget {
  const _DeviceAssignRow({
    required this.device,
    required this.currentMediaName,
    required this.alreadyAssigned,
    required this.isSelected,
    required this.isCurrent,
    required this.enabled,
    required this.onToggle,
    this.result,
    this.errorReason,
  });

  final Device device;
  final String? currentMediaName;

  /// Este medio ya esta asignado al dispositivo: no seleccionable.
  final bool alreadyAssigned;
  final bool isSelected;

  /// Fila que se esta enviando ahora.
  final bool isCurrent;
  final _RowResult? result;
  final String? errorReason;
  final bool enabled;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: CauceColors.creamSurfaceContainerLow,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: enabled ? onToggle : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          child: Row(
            children: [
              result == _RowResult.ok
                  ? const Icon(
                      Icons.check_circle,
                      size: 22,
                      color: CauceColors.success,
                    )
                  : result == _RowResult.error
                  ? const Icon(
                      Icons.error_outline,
                      size: 22,
                      color: CauceColors.error,
                    )
                  : isCurrent
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        color: CauceColors.creamPrimary,
                      ),
                    )
                  : Checkbox(
                      value: alreadyAssigned ? false : isSelected,
                      onChanged: enabled ? (_) => onToggle() : null,
                    ),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            device.name,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: CauceTheme.displayFont,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: CauceColors.creamOnSurface,
                            ),
                          ),
                        ),
                        if (alreadyAssigned)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: CauceColors.creamSurfaceContainerHigh,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: const Text(
                              'Ya asignado',
                              style: TextStyle(
                                fontFamily: CauceTheme.bodyFont,
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: CauceColors.creamOnSurfaceVariant,
                              ),
                            ),
                          )
                        else
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: device.wsConnected
                                  ? CauceColors.success
                                  : CauceColors.creamOnSurfaceVariant,
                              shape: BoxShape.circle,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      errorReason ??
                          'Contenido actual: ${currentMediaName ?? 'sin asignar'}',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: CauceTheme.bodyFont,
                        fontSize: 11,
                        color: errorReason != null
                            ? CauceColors.error
                            : CauceColors.creamOnSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Chip de seleccion de superficie de reproduccion para medios `url`
/// dentro del sheet de asignacion: WebView (en la app) o pestana
/// fullscreen de Chrome por encima del kiosk. Estadoles binario: el
/// estado vive en `_AssignSheetState._displayMode`.
class _SurfaceChip extends StatelessWidget {
  const _SurfaceChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? CauceColors.creamPrimary : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color:
                selected
                    ? CauceColors.creamPrimary
                    : CauceColors.creamSurfaceContainerHigh,
            width: selected ? 2 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: selected
                  ? CauceColors.maroon
                  : CauceColors.creamOnSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: CauceTheme.bodyFont,
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected
                      ? CauceColors.maroon
                      : CauceColors.creamOnSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Dialogo de edicion de un medio (PATCH /api/media/{id}): nombre
/// siempre; direccion del enlace solo cuando el medio es de tipo url
/// (los archivos subidos no tienen direccion editable). Los errores
/// del servidor quedan dentro del dialogo; con exito hace pop con el
/// medio actualizado (la pantalla lo adopta y revalida la
/// biblioteca).
class _EditMediaDialog extends StatefulWidget {
  const _EditMediaDialog({required this.media});

  final Media media;

  @override
  State<_EditMediaDialog> createState() => _EditMediaDialogState();
}

class _EditMediaDialogState extends State<_EditMediaDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _urlController;

  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.media.name);
    _urlController = TextEditingController(text: widget.media.externalUrl ?? '');
  }

  @override
  void dispose() {
    _nameController.dispose();
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _nameController.text.trim();
    final url = _urlController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'El nombre no puede quedar vacio.');
      return;
    }
    if (widget.media.isUrl) {
      final parsed = Uri.tryParse(url);
      final valid =
          parsed != null &&
          (parsed.scheme == 'http' || parsed.scheme == 'https');
      if (!valid) {
        setState(
          () => _error = 'Introduce una direccion http/https valida.',
        );
        return;
      }
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final service = context.read<MediaLibraryController>().service;
      final edited = await service.updateMedia(
        widget.media.id,
        name: name,
        url: widget.media.isUrl ? url : null,
      );
      if (!mounted) return;
      Navigator.of(context).pop(edited);
    } on ApiException catch (e) {
      setState(() {
        _saving = false;
        _error = e.isAuthError
            ? 'No tienes permiso para editar este medio.'
            : e.message;
      });
    } catch (_) {
      setState(() {
        _saving = false;
        _error = 'No se pudo guardar el cambio.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: CauceColors.cream,
      title: const Text(
        'Editar Medio',
        style: TextStyle(
          fontFamily: CauceTheme.displayFont,
          fontWeight: FontWeight.w700,
          color: CauceColors.maroon,
        ),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _nameController,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Nombre'),
          ),
          const SizedBox(height: 12),
          if (widget.media.isUrl) ...[
            TextField(
              controller: _urlController,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Direccion del enlace',
                hintText: 'https://...',
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'El servidor nunca descarga el enlace; solo guarda la direccion.',
              style: TextStyle(
                fontFamily: CauceTheme.bodyFont,
                fontSize: 11,
                color: CauceColors.creamOnSurfaceVariant,
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(color: CauceColors.error)),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: const Text('Guardar'),
        ),
      ],
    );
  }
}
