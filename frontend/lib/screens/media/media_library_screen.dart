/// Biblioteca de medios.
///
/// El listado, los filtros y la busqueda consumen
/// [MediaLibraryController] (GET /api/media). Subir y eliminar
/// requieren `content.manage` y solo se muestran cuando la sesion lo
/// permite; el backend sigue siendo la autoridad (403 como red de
/// seguridad). La distribucion a dispositivos llega en una fase
/// posterior.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app.dart';
import '../../controllers/media_library_controller.dart';
import '../../core/capabilities.dart';
import '../../core/theme/cauce_colors.dart';
import '../../core/theme/cauce_theme.dart';
import '../../models/media.dart';
import '../../widgets/cauce_filter_bar.dart';
import '../../widgets/media_picker_sheet.dart';
import '../../widgets/cauce_headers.dart';
import '../../widgets/organic_background.dart';

class MediaLibraryScreen extends StatefulWidget {
  const MediaLibraryScreen({super.key});

  @override
  State<MediaLibraryScreen> createState() => _MediaLibraryScreenState();
}

class _MediaLibraryScreenState extends State<MediaLibraryScreen> {
  /// Busqueda en vivo (la duena de la letra es [CauceFilterBar]).
  String _query = '';

  /// null = todos; si no, media_type exacto.
  String? _typeFilter;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<MediaLibraryController>().ensureLoaded();
    });
  }

  @override
  void dispose() {
    super.dispose();
  }

  /// Pastilla rapida de tipo: alterna el filtro del tipo [filter];
  /// tocar la activa vuelve a "todos". Solo icono, con el acento del
  /// tipo de medio; el nombre queda en tooltip y semantica.
  CauceQuickFilter _mediaPill({
    required String label,
    required String filter,
    required IconData icon,
    required Color accent,
  }) {
    return CauceQuickFilter(
      icon: icon,
      label: label,
      selected: _typeFilter == filter,
      onTap: () => setState(
        () => _typeFilter = _typeFilter == filter ? null : filter,
      ),
      iconColor: accent,
      selectedColor: accent,
    );
  }

  /// Las pastillas cubren TODOS los filtros de la biblioteca: no hay
  /// boton "Filtros" ni panel adicional.

  List<Media> _filtered(List<Media> media) {
    final query = _query.trim().toLowerCase();
    final result = media
        .where(
          (m) =>
              (_typeFilter == null || m.mediaType == _typeFilter) &&
              (query.isEmpty ||
                  m.name.toLowerCase().contains(query) ||
                  (m.mimeType ?? '').toLowerCase().contains(query)),
        )
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final canManage = canManageContent(context);
    return Stack(
      children: [
        const ColoredBox(color: CauceColors.peachSurface),
        const OrganicBackground(
          topRight: true,
          bottomLeft: true,
          baseColor: CauceColors.peachSurface,
        ),
        Column(
          children: [
            TabHeader(
              title: 'Biblioteca',
              onAvatarTap: () =>
                  Navigator.of(context).pushNamed(Routes.profile),
            ),
            Expanded(
              child: Consumer<MediaLibraryController>(
                builder: (context, controller, _) {
                  return Stack(
                    children: [
                      RefreshIndicator(
                        color: CauceColors.peachPrimary,
                        onRefresh: () => controller.refresh(),
                        child: SingleChildScrollView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(24, 16, 24, 140),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              CauceFilterBar(
                                query: _query,
                                searchHint: 'Buscar por nombre o formato...',
                                onQueryChanged: (value) =>
                                    setState(() => _query = value),
                                // Pastillas rapidas: cubren TODOS los
                                // filtros de la biblioteca, por eso no
                                // hay boton "Filtros". Solo iconos, con
                                // el acento del tipo de medio.
                                quickFilters: [
                                  _mediaPill(
                                    label: 'Imagen',
                                    filter: 'image',
                                    icon: Icons.image,
                                    accent: CauceColors.teal,
                                  ),
                                  _mediaPill(
                                    label: 'Video',
                                    filter: 'video',
                                    icon: Icons.movie,
                                    accent: CauceColors.darkTeal,
                                  ),
                                  _mediaPill(
                                    label: 'PDF',
                                    filter: 'pdf',
                                    icon: Icons.picture_as_pdf,
                                    accent: CauceColors.maroon,
                                  ),
                                  _mediaPill(
                                    label: 'Enlace',
                                    filter: 'url',
                                    icon: Icons.link,
                                    accent: CauceColors.maroon,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              ..._buildBody(context, controller),
                            ],
                          ),
                        ),
                      ),
                      if (canManage)
                        Positioned(
                          right: 16,
                          bottom: 16,
                          child: FloatingActionButton.extended(
                            onPressed: () => Navigator.of(
                              context,
                            ).pushNamed(Routes.mediaRegister),
                            backgroundColor: CauceColors.peachPrimaryContainer,
                            foregroundColor: Colors.white,
                            icon: const Icon(Icons.add_circle, size: 22),
                            label: const Text(
                              'Nuevo Medio',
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
    MediaLibraryController controller,
  ) {
    if (controller.status == MediaLibraryStatus.loading &&
        controller.media.isEmpty) {
      return const [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 48),
          child: Center(
            child: CircularProgressIndicator(color: CauceColors.peachPrimary),
          ),
        ),
      ];
    }
    if (controller.status == MediaLibraryStatus.error &&
        controller.media.isEmpty) {
      return [
        _NoticeCard(
          icon: Icons.wifi_off,
          message:
              controller.errorMessage ??
              'No fue posible consultar la biblioteca.',
          actionLabel: 'Reintentar',
          onAction: () => controller.refresh(),
        ),
      ];
    }
    final media = controller.media;
    if (media.isEmpty) {
      return const [
        _NoticeCard(
          icon: Icons.video_library_outlined,
          message:
              'La biblioteca esta vacia. Sube una imagen o video, o registra '
              'un enlace para comenzar.',
        ),
      ];
    }
    final filtered = _filtered(media);
    if (filtered.isEmpty) {
      return const [
        _NoticeCard(
          icon: Icons.search_off,
          message: 'Ningun medio coincide con la busqueda o los filtros.',
        ),
      ];
    }
    return [
      for (final item in filtered) ...[
        MediaCard(
          key: ValueKey(
            'media_${item.id}_${item.updatedAt.millisecondsSinceEpoch}',
          ),
          media: item,
        ),
        const SizedBox(height: 8),
      ],
      if (controller.hasMore) ...[
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: () => controller.loadMore(),
          style: OutlinedButton.styleFrom(
            foregroundColor: CauceColors.peachPrimary,
            side: BorderSide(color: CauceColors.peachPrimaryContainer),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(999),
            ),
          ),
          icon: const Icon(Icons.expand_more, size: 20),
          label: const Text(
            'Cargar mas',
            style: TextStyle(
              fontFamily: CauceTheme.displayFont,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
      if (controller.errorMessage != null && media.isNotEmpty) ...[
        const SizedBox(height: 4),
        Text(
          controller.errorMessage!,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: CauceTheme.bodyFont,
            fontSize: 11,
            color: CauceColors.peachOnSurfaceVariant,
          ),
        ),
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

/// Fila de medio de la biblioteca: nombre arriba, tipo debajo y la
/// miniatura (o lienzo de tipo) en un cuadro a la derecha. Una sola
/// columna: el nombre ocupa todo el ancho disponible.
class MediaCard extends StatelessWidget {
  const MediaCard({super.key, required this.media});

  final Media media;

  Color get _accent => switch (media.mediaType) {
    'image' => CauceColors.teal,
    'video' => CauceColors.darkTeal,
    _ => CauceColors.maroon,
  };

  @override
  Widget build(BuildContext context) {
    final thumbnails = context.read<MediaLibraryController>().thumbnails;
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () =>
            Navigator.of(context).pushNamed(Routes.mediaDetail, arguments: media),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 64,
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
                      maxLines: 2,
                      style: const TextStyle(
                        fontFamily: CauceTheme.displayFont,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: CauceColors.peachOnSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Icon(
                          media.typeIcon,
                          size: 14,
                          color: _accent.withValues(alpha: 0.85),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          media.typeLabel,
                          style: const TextStyle(
                            fontFamily: CauceTheme.bodyFont,
                            fontSize: 11,
                            color: CauceColors.peachOnSurfaceVariant,
                          ),
                        ),
                      ],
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

