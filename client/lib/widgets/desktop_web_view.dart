import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart' as inapp;

import '../services/url_load_gate.dart';

/// WebView in-app a pantalla completa para los medios `url` en
/// escritorio: WebView2 (Edge/Chromium) en Windows y WPE WebKit en
/// Linux, ambos vía flutter_inappwebview.
///
/// La experiencia vive DENTRO de la ventana del cliente: al cambiar
/// de medio el widget se desmonta y la web desaparece con él; el foco
/// jamás sale del kiosk (nada que cerrar ni que traer al frente).
///
/// - Sin capas de bloqueo de entrada: ratón, lápiz y táctil llegan
///   nativos al WebView.
/// - JavaScript habilitado (las webs modernas lo exigen), zoom
///   deshabilitado y fondo negro mientras carga.
/// - Reporta una sola vez vía [onLoadResult] si la página quedó en
///   pantalla (true) o no (false + motivo), vía [UrlLoadGate] — el
///   mismo contrato que el [KioskWebView] de Android.
class DesktopWebView extends StatefulWidget {
  const DesktopWebView({
    super.key,
    required this.initialUrl,
    required this.onLoadResult,
    this.loadTimeout = const Duration(seconds: 30),
  });

  final Uri initialUrl;
  final Duration loadTimeout;

  final void Function(bool displayed, String? error) onLoadResult;

  @override
  State<DesktopWebView> createState() => _DesktopWebViewState();
}

class _DesktopWebViewState extends State<DesktopWebView> {
  late final UrlLoadGate _gate;

  @override
  void initState() {
    super.initState();
    _gate = UrlLoadGate(
      timeout: widget.loadTimeout,
      onResult: widget.onLoadResult,
    );
  }

  @override
  void dispose() {
    _gate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox.expand(
      // Fondo negro mientras la primera página llega (el contenido
      // del WebView pinta encima cuando carga).
      child: ColoredBox(
        color: Colors.black,
        child: inapp.InAppWebView(
          key: ValueKey('desktop-web-view:${widget.initialUrl}'),
          initialUrlRequest: inapp.URLRequest(
            url: inapp.WebUri(widget.initialUrl.toString()),
          ),
          initialSettings: inapp.InAppWebViewSettings(
            javaScriptEnabled: true,
            supportZoom: false,
          ),
          onLoadStop: (controller, url) => _gate.pageFinished(),
          onReceivedError: (controller, request, error) {
            // Solo falla la asignación si no cargó la página en sí;
            // errores de subrecursos (imágenes, scripts...) no abortan.
            if (request.isForMainFrame ?? false) {
              _gate.mainFrameError(error.description);
            }
          },
        ),
      ),
    );
  }
}
