/// Selector de medios de la biblioteca, compartido por la pestana de
/// dispositivos y la asignacion desde el detalle.
///
/// Filtrable por tipo, con el medio vigente marcado como "Actual" y
/// confirmacion explicita antes del PUT. La asignacion en si la hace
/// la pantalla dueña (DevicesScreen / DeviceDetailScreen) al recibir
/// [onSelected].
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../controllers/media_library_controller.dart';
import '../../core/theme/cauce_colors.dart';
import '../../core/theme/cauce_theme.dart';
import '../../models/media.dart';
import '../../services/thumbnail_service.dart';

/// Selector de medios de la biblioteca para reemplazar la asignacion
/// del dispositivo: filtrable por tipo, con el medio vigente marcado
/// como "Actual" y confirmacion explicita antes del PUT.
class MediaPickerSheet extends StatefulWidget {
  const MediaPickerSheet({
    super.key,
    required this.currentMediaId,
    required this.thumbnails,
    required this.onSelected,
    this.isVrHeadset = false,
  });

  final int? currentMediaId;
  final ThumbnailService thumbnails;

  /// El dispositivo es un visor VR: su navegador es la única
  /// superficie con WebXR, así que el selector de superficie no aplica
  /// (el servidor manda el enlace al navegador del visor).
  final bool isVrHeadset;

  /// Medio elegido y superficie de reproduccion para medios `url`
  /// ('webview' | 'external'; null cuando el medio no es enlace).
  final void Function(Media media, String? displayMode) onSelected;

  @override
  State<MediaPickerSheet> createState() => _MediaPickerSheetState();
}

class _MediaPickerSheetState extends State<MediaPickerSheet> {
  static const List<(String, String)> _filters = [
    ('all', 'Todos'),
    ('image', 'Imagen'),
    ('video', 'Video'),
    ('url', 'Enlace'),
  ];

  String _filter = 'all';
  Media? _selected;

  /// Superficie para el enlace seleccionado: 'webview' (Navegador
  /// Sencillo, dentro del cliente) | 'external' (Chrome fullscreen).
  String _displayMode = 'webview';

  @override
  Widget build(BuildContext context) {
    // En vivo: el sheet observa el controlador compartido. Al abrir se
    // lanza una revalidacion (ver _openMediaPicker): si la primera
    // carga fue offline, la lista se llena sola cuando llega la red.
    final library = context.watch<MediaLibraryController>();
    final media = library.media;
    final items = media
        .where((m) => _filter == 'all' || m.mediaType == _filter)
        .toList();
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
            const Text(
              'CAMBIAR CONTENIDO',
              style: TextStyle(
                fontFamily: CauceTheme.displayFont,
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: CauceColors.maroon,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Elige el medio que reproducira este dispositivo. La '
              'sincronizacion llega cuando el dispositivo lo reporte.',
              style: TextStyle(
                fontFamily: CauceTheme.bodyFont,
                fontSize: 12,
                height: 1.4,
                color: CauceColors.peachOnSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                for (final (value, label) in _filters)
                  _filterChip(value, label, _filter == value),
              ],
            ),
            const SizedBox(height: 10),
            if (media.isEmpty)
              _emptyLibraryArea(library)
            else if (items.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  'No hay medios en la biblioteca con este filtro.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: CauceTheme.bodyFont,
                    fontSize: 13,
                    color: CauceColors.peachOnSurfaceVariant,
                  ),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final m = items[index];
                    final isSelected = _selected?.id == m.id;
                    return _MediaRow(
                      media: m,
                      thumbnails: widget.thumbnails,
                      isCurrent: m.id == widget.currentMediaId,
                      isSelected: isSelected,
                      onTap: () => setState(() => _selected = isSelected ? null : m),
                    );
                  },
                ),
              ),
            const SizedBox(height: 12),
            if (_selected != null && _selected!.isUrl) ...[
              if (widget.isVrHeadset) ...[
                const Text(
                  'En visores VR el enlace abre siempre en el navegador '
                  'del visor: es la única superficie con VR (WebXR).',
                  style: TextStyle(
                    fontFamily: CauceTheme.bodyFont,
                    fontSize: 11,
                    height: 1.4,
                    color: CauceColors.peachOnSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
              ] else ...[
                const Text(
                  'REPRODUCIR EN',
                  style: TextStyle(
                    fontFamily: CauceTheme.bodyFont,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.4,
                    color: CauceColors.peachOnSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    _modeChip(
                      'webview',
                      'Navegador Sencillo',
                      Icons.web_outlined,
                    ),
                    const SizedBox(width: 8),
                    _modeChip('external', 'Chrome', Icons.open_in_new),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  _displayMode == 'external'
                      ? 'El enlace abre en Chrome a pantalla completa sobre el '
                            'kiosk (para AR con camara). El dispositivo sigue en '
                            'linea; cambiar de contenido cierra la web.'
                      : 'El enlace se muestra en el Navegador Sencillo del '
                            'cliente. Si la experiencia no corre ahi (p. ej. AR '
                            'con camara), elige Chrome.',
                  style: const TextStyle(
                    fontFamily: CauceTheme.bodyFont,
                    fontSize: 11,
                    height: 1.4,
                    color: CauceColors.peachOnSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
              ],
            ],
            FilledButton.icon(
              onPressed: _selected == null
                  ? null
                  : () => widget.onSelected(
                      _selected!,
                      _selected!.isUrl ? _displayMode : null,
                    ),
              style: FilledButton.styleFrom(
                backgroundColor: CauceColors.creamPrimary,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: const StadiumBorder(),
              ),
              icon: const Icon(Icons.playlist_add_check, size: 18),
              label: Text(
                _selected == null
                    ? 'Selecciona un medio'
                    : 'Asignar "${_selected!.name}"',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Sin medios cargados en el sheet: estado en vivo de la biblioteca
  /// compartida — spinner en carga, mensaje con reintento en fallo (la
  /// revalidacion es la misma [MediaLibraryController.refresh] que
  /// llena el resto de la app) o aviso de biblioteca vacia.
  Widget _emptyLibraryArea(MediaLibraryController library) {
    final status = library.status;
    final loading = status == MediaLibraryStatus.loading;
    final error = status == MediaLibraryStatus.error;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Column(
        children: [
          if (loading)
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          const SizedBox(height: 10),
          Text(
            switch (status) {
              MediaLibraryStatus.loading => 'Cargando biblioteca...',
              MediaLibraryStatus.error => 'No fue posible cargar la biblioteca.',
              _ => 'La biblioteca esta vacia. Sube medios desde la pestana Biblioteca.',
            },
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: CauceTheme.bodyFont,
              fontSize: 13,
              color: CauceColors.peachOnSurfaceVariant,
            ),
          ),
          if (error) ...[
            const SizedBox(height: 12),
            FilledButton(
              onPressed: library.refresh,
              style: FilledButton.styleFrom(
                backgroundColor: CauceColors.peachPrimaryContainer,
              ),
              child: const Text('Reintentar'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _modeChip(String value, String label, IconData icon) {
    final active = _displayMode == value;
    return Expanded(
      child: Material(
        color: active
            ? CauceColors.creamPrimary
            : CauceColors.peachSurfaceContainer.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => setState(() => _displayMode = value),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 15,
                  color: active ? CauceColors.maroon : CauceColors.darkTeal,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: CauceTheme.displayFont,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: active ? CauceColors.maroon : CauceColors.darkTeal,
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

  Widget _filterChip(String value, String label, bool active) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: Material(
          color: active
              ? CauceColors.creamPrimary
              : CauceColors.peachSurfaceContainer.withValues(alpha: 0.5),
          shape: const StadiumBorder(),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: () => setState(() => _filter = value),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: CauceTheme.displayFont,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: active ? CauceColors.cream : CauceColors.darkTeal,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Miniatura estable de un medio de la biblioteca: el Future se
/// resuelve una vez por medio (id + updated_at) para no reencolar
/// descargas en cada rebuild del sondeo.
class MediaThumbnail extends StatefulWidget {
  const MediaThumbnail({super.key, required this.media, required this.thumbnails});

  final Media media;
  final ThumbnailService thumbnails;

  @override
  State<MediaThumbnail> createState() => _MediaThumbnailState();
}

class _MediaThumbnailState extends State<MediaThumbnail> {
  Future<Uint8List?>? _future;

  @override
  void initState() {
    super.initState();
    _future = widget.thumbnails.thumbnail(
      widget.media,
      size: ThumbnailSize.card,
    );
  }

  @override
  void didUpdateWidget(covariant MediaThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.media.id != widget.media.id ||
        oldWidget.media.updatedAt != widget.media.updatedAt) {
      _future = widget.thumbnails.thumbnail(
        widget.media,
        size: ThumbnailSize.card,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: _future,
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes != null) {
          return Image.memory(
            bytes,
            fit: BoxFit.cover,
            width: double.infinity,
            height: double.infinity,
            errorBuilder: (_, _, _) => TypeCanvas(media: widget.media),
          );
        }
        return TypeCanvas(media: widget.media);
      },
    );
  }
}

/// Lienzo de degradado con el icono de tipo del medio (o el aviso
/// correspondiente cuando falta el dato).
class TypeCanvas extends StatelessWidget {
  const TypeCanvas({super.key, required this.media, this.hint});

  final Media? media;

  /// Texto alternativo cuando no hay medio que mostrar.
  final String? hint;

  @override
  Widget build(BuildContext context) {
    // Sin etiqueta de tipo: la pastilla de la cabecera ya lo muestra.
    final label = hint ?? '';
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              media?.typeIcon ?? Icons.tv,
              size: 34,
              color: CauceColors.cream.withValues(alpha: 0.9),
            ),
            if (label.isNotEmpty) ...[
              const SizedBox(height: 8),
              Flexible(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: CauceTheme.bodyFont,
                    fontSize: 12,
                    color: CauceColors.cream.withValues(alpha: 0.8),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Fila de medio del selector: miniatura, nombre, tipo y marca de
/// "Actual" para el medio vigente (no seleccionable: reasignar el
/// mismo medio solo incrementaria la revision).
class _MediaRow extends StatelessWidget {
  const _MediaRow({
    required this.media,
    required this.thumbnails,
    required this.isCurrent,
    required this.isSelected,
    required this.onTap,
  });

  final Media media;
  final ThumbnailService thumbnails;
  final bool isCurrent;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: isSelected
          ? CauceColors.peachSurfaceContainer
          : CauceColors.peachSurfaceContainer.withValues(alpha: 0.35),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: isCurrent ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: media.isImage
                      ? MediaThumbnail(media: media, thumbnails: thumbnails)
                      : TypeCanvas(media: media),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      media.name,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: CauceTheme.displayFont,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: CauceColors.darkTeal,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      media.typeLabel,
                      style: const TextStyle(
                        fontFamily: CauceTheme.bodyFont,
                        fontSize: 11,
                        color: CauceColors.peachSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (isCurrent)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: CauceColors.peachSurfaceContainerLow,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: const Text(
                    'Actual',
                    style: TextStyle(
                      fontFamily: CauceTheme.displayFont,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: CauceColors.darkTeal,
                    ),
                  ),
                )
              else
                Icon(
                  isSelected
                      ? Icons.check_circle
                      : Icons.radio_button_unchecked,
                  size: 20,
                  color: isSelected
                      ? CauceColors.success
                      : CauceColors.peachSecondary,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
