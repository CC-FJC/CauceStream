import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';

/// Bitmap de una página de PDF ya renderizada por el adaptador pdfx
/// (bytes decodificables por Image.memory + relación alto/ancho real
/// de la página, para dimensionar el tile antes de decodificar).
class PdfPageBitmap {
  const PdfPageBitmap({
    required this.bytes,
    required this.aspect,
  });

  final Uint8List bytes;

  /// Alto/ancho de la página (p. ej. A4 vertical ≈ 1.414).
  final double aspect;
}

/// Reproductor de PDF del kiosk, sobre un [renderPage] inyectable
/// (pdfx en producción, fakes en pruebas).
///
/// Dos perfiles de navegación:
/// - **Tablet** ([television] false): lista vertical CONTINUA; cada
///   página queda debajo de la anterior y se recorre con scroll táctil
///   (o rueda/trackpad). Páginas renderizadas bajo demanda con caché
///   LRU en memoria.
/// - **TV** ([television] true): una página por pantalla con PageView
///   vertical y navegación por control remoto: D-pad abajo/derecha
///   pasa página, arriba/izquierda retrocede, con indicador discreto
///   "n/N". Sin física de scroll: el control siempre salta páginas
///   completas.
///
/// [onFirstPageRendered] reporta (una sola vez) si la primera página
/// llegó a pantalla: es el ACK de "medio en pantalla" del protocolo.
class PdfPagesView extends StatefulWidget {
  const PdfPagesView({
    super.key,
    required this.pageCount,
    required this.renderPage,
    required this.television,
    this.onFirstPageRendered,
  });

  /// Total de páginas del documento (>= 1).
  final int pageCount;

  /// (número de página 1-based) -> bitmap o null si la página no se
  /// pudo renderizar. El contrato del adaptador garantiza serialización
  /// (pdfx/Android no permite renderizado paralelo).
  final Future<PdfPageBitmap?> Function(int pageNumber) renderPage;

  /// Perfil TV: PageView + control remoto. Tablet: lista continua.
  final bool television;

  final ValueChanged<bool>? onFirstPageRendered;

  /// Páginas conservadas en memoria (LRU): el resto se re-renderiza al
  /// volver a ellas. A ~8 MB por página en 1080p, el tope es manejable
  /// en tablet/TV; renderizar TODO un PDF largo de golpe no lo es.
  static const int maxCachedPages = 10;

  @override
  State<PdfPagesView> createState() => _PdfPagesViewState();
}

class _PdfPagesViewState extends State<PdfPagesView> {
  /// Cache LRU: el orden de inserción del LinkedHashMap es el de uso;
  /// un acceso re-inserta al final y la expulsión elimina la cabeza.
  final LinkedHashMap<int, PdfPageBitmap> _cache = LinkedHashMap();
  final Map<int, Future<PdfPageBitmap?>> _inFlight = {};

  PageController? _pageController;
  int _currentPage = 0; // 0-based para el PageView
  bool _firstRenderReported = false;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _pageController?.dispose();
    super.dispose();
  }

  void _reportFirstRender(bool ok) {
    if (_firstRenderReported || _disposed) return;
    _firstRenderReported = true;
    widget.onFirstPageRendered?.call(ok);
  }

  /// Solicita el bitmap de una página: cacheada, en vuelo, o render
  /// nuevo. Nunca lanza: una página que no se puede renderizar es null.
  Future<PdfPageBitmap?> _bitmapFor(int pageNumber) {
    final cached = _cache.remove(pageNumber);
    if (cached != null) {
      _cache[pageNumber] = cached;
      return Future.value(cached);
    }
    final flying = _inFlight[pageNumber];
    if (flying != null) return flying;
    final render = _renderAndCache(pageNumber);
    _inFlight[pageNumber] = render;
    return render;
  }

  Future<PdfPageBitmap?> _renderAndCache(int pageNumber) async {
    PdfPageBitmap? bitmap;
    try {
      bitmap = await widget.renderPage(pageNumber);
    } catch (e) {
      debugPrint(
        '[CAUCE] No se pudo renderizar la página $pageNumber del PDF: $e',
      );
    }
    _inFlight.remove(pageNumber);
    if (bitmap != null) {
      _cache[pageNumber] = bitmap;
      while (_cache.length > PdfPagesView.maxCachedPages) {
        _cache.remove(_cache.keys.first);
      }
    }
    if (pageNumber == 1) _reportFirstRender(bitmap != null);
    return bitmap;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.pageCount <= 0) return const SizedBox.shrink();
    // La página 1 es el ACK del medio: se pide desde el primer build
    // aunque algún layout no llegara a pintar el índice 0.
    _bitmapFor(1);
    return widget.television
        ? _buildTelevisionPager()
        : _buildContinuousList();
  }

  /// Tablet: scroll vertical continuo — página n+1 debajo de la n.
  Widget _buildContinuousList() {
    return ColoredBox(
      color: Colors.black,
      child: ListView.builder(
        key: const ValueKey('pdf-pages-list'),
        padding: const EdgeInsets.only(bottom: 24),
        itemCount: widget.pageCount,
        scrollCacheExtent: const ScrollCacheExtent.pixels(900),
        itemBuilder: (context, index) {
          return _buildPageTile(pageNumber: index + 1, expand: true);
        },
      ),
    );
  }

  /// TV: una página por pantalla, navegación por D-pad.
  Widget _buildTelevisionPager() {
    _pageController ??= PageController(initialPage: _currentPage)
      ..addListener(() {
        if (_disposed) return;
        final page = _pageController!.page;
        if (page == null) return;
        final rounded = page.round();
        if (rounded != _currentPage) {
          setState(() => _currentPage = rounded);
        }
      });
    return Focus(
      autofocus: true,
      onKeyEvent: _handleTvKey,
      child: Stack(
        children: [
          PageView.builder(
            key: const ValueKey('pdf-pages-pager'),
            controller: _pageController,
            scrollDirection: Axis.vertical,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: widget.pageCount,
            itemBuilder: (context, index) {
              return _buildPageTile(pageNumber: index + 1, expand: false);
            },
          ),
          Positioned(
            key: const ValueKey('pdf-pages-indicator'),
            right: 28,
            bottom: 20,
            child: Text(
              '${_currentPage + 1} / ${widget.pageCount}',
              style: const TextStyle(color: Colors.white54, fontSize: 15),
            ),
          ),
        ],
      ),
    );
  }

  KeyEventResult _handleTvKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final next = key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowRight;
    final previous = key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowLeft;
    if (!next && !previous) return KeyEventResult.ignored;
    final target = (_currentPage + (next ? 1 : -1)).clamp(
      0,
      widget.pageCount - 1,
    );
    if (target == _currentPage) return KeyEventResult.handled;
    _pageController?.animateToPage(
      target,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
    return KeyEventResult.handled;
  }

  /// Tile de una página: ["cargando"] -> bitmap con su aspecto real.
  /// [expand] true (tablet) ocupa el ancho completo de la lista; false
  /// (TV) queda centrado y ajustado al viewport.
  Widget _buildPageTile({required int pageNumber, required bool expand}) {
    final bitmap = _cacheLookup(pageNumber);
    final Widget content;
    if (bitmap != null) {
      content = AspectRatio(
        aspectRatio: 1 / bitmap.aspect,
        child: Image.memory(
          bitmap.bytes,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          filterQuality: FilterQuality.low,
        ),
      );
    } else {
      content = FutureBuilder<PdfPageBitmap?>(
        future: _bitmapFor(pageNumber),
        builder: (context, snapshot) {
          final rendered = snapshot.data;
          if (rendered != null) {
            return AspectRatio(
              aspectRatio: 1 / rendered.aspect,
              child: Image.memory(
                rendered.bytes,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                filterQuality: FilterQuality.low,
              ),
            );
          }
          if (snapshot.connectionState == ConnectionState.done) {
            // null: la página no se pudo renderizar.
            return const _PdfPageError();
          }
          return const _PdfPageLoading();
        },
      );
    }
    Widget tile = ColoredBox(
      color: Colors.white,
      child: content,
    );
    if (!expand) tile = Center(child: tile);
    return Padding(
      key: ValueKey('pdf-page-$pageNumber'),
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 6),
      child: tile,
    );
  }

  PdfPageBitmap? _cacheLookup(int pageNumber) {
    final cached = _cache.remove(pageNumber);
    if (cached == null) return null;
    _cache[pageNumber] = cached;
    return cached;
  }
}

/// Marcador mientras una página se renderiza (no se conoce su alto
/// real hasta tener el bitmap).
class _PdfPageLoading extends StatelessWidget {
  const _PdfPageLoading();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      height: 380,
      child: Center(
        child: CircularProgressIndicator(color: Colors.black26),
      ),
    );
  }
}

/// Página que falló: no tumba la lista; el resto del PDF sigue arriba.
class _PdfPageError extends StatelessWidget {
  const _PdfPageError();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      height: 380,
      child: Center(
        child: Text(
          'No se pudo mostrar esta página',
          style: TextStyle(color: Colors.black45),
        ),
      ),
    );
  }
}
