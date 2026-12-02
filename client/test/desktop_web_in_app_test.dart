// Medio `url` en escritorio (Windows/Linux): el modo webview corre
// DENTRO de la app (WebView2 en Windows, WPE WebKit en Linux, mismo
// widget DesktopWebView) con el contrato de carga del UrlLoadGate,
// mientras que el modo `external` abre el navegador del sistema por
// url_launcher — SIN Custom Tabs (pestaña fullscreen de Chrome con
// keep-alive), que sigue siendo exclusivo de Android/iOS.
// El binding de test corre como Android por defecto, así que cada
// caso sobreescribe la plataforma del binding.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:url_launcher_platform_interface/link.dart'
    show LinkDelegate;
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'package:cauce_stream/main.dart';
import 'package:cauce_stream/models/playback_message.dart';
import 'package:cauce_stream/screens/auto_playback_screen.dart';
import 'package:cauce_stream/services/playback_socket_service.dart';
import 'package:cauce_stream/widgets/desktop_web_view.dart';

const _deviceChannel = MethodChannel('cauce_stream/device');
const _tabsChannel =
    MethodChannel('plugins.flutter.droibit.github.io/custom_tabs');

/// Lanzador simulado: registra las URLs abiertas en el navegador del
/// sistema y devuelve el resultado pedido.
class _MockLauncher extends UrlLauncherPlatform {
  final List<String> launchedUrls = [];
  bool launchResult = true;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launchedUrls.add(url);
    return launchResult;
  }

  @override
  Future<bool> canLaunch(String url) async => true;

  @override
  Future<void> closeWebView() async {}

  @override
  LinkDelegate? get linkDelegate => null;
}

/// Contadores de los canales nativos: keep-alive/cierre del kiosk y
/// Custom Tabs (que NO debe usarse en escritorio).
class _ChannelCalls {
  int startKeepAlive = 0;
  int stopKeepAlive = 0;
  int reorderToFront = 0;
  int customTabLaunch = 0;
}

_ChannelCalls _mockChannels() {
  final calls = _ChannelCalls();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  messenger.setMockMethodCallHandler(
    _deviceChannel,
    (message) async {
      switch (message.method) {
        case 'startKeepAlive':
          calls.startKeepAlive++;
          return null;
        case 'stopKeepAlive':
          calls.stopKeepAlive++;
          return null;
        case 'reorderKioskToFront':
          calls.reorderToFront++;
          return null;
      }
      return null;
    },
  );

  messenger.setMockMethodCallHandler(
    _tabsChannel,
    (message) async {
      if (message.method == 'launch') {
        calls.customTabLaunch++;
      }
      return null;
    },
  );

  return calls;
}

void _clearChannelMocks() {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_deviceChannel, null);
  messenger.setMockMethodCallHandler(_tabsChannel, null);
}

/// Instala el lanzador simulado y lo desmonta al terminar.
_MockLauncher _mockLauncher() {
  final original = UrlLauncherPlatform.instance;
  final launcher = _MockLauncher();
  UrlLauncherPlatform.instance = launcher;
  addTearDown(() => UrlLauncherPlatform.instance = original);
  return launcher;
}

/// Vista de URL falsa con el contrato de KioskWebView/DesktopWebView
/// (inyectada vía urlViewBuilder): resuelve el resultado tras montar.
class _FakeUrlView extends StatefulWidget {
  const _FakeUrlView({
    required this.url,
    required this.onLoadResult,
    this.outcome,
  });

  final Uri url;
  final void Function(bool displayed, String? error) onLoadResult;
  final bool? outcome;

  @override
  State<_FakeUrlView> createState() => _FakeUrlViewState();
}

class _FakeUrlViewState extends State<_FakeUrlView> {
  @override
  void initState() {
    super.initState();
    final outcome = widget.outcome;
    if (outcome != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        widget.onLoadResult(outcome, outcome ? null : 'fallo simulado');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.blue,
      child: Center(child: Text('web:${widget.url}')),
    );
  }
}

AssignmentMedia _mediaUrl(String name) => AssignmentMedia(
      name: name,
      mediaType: PlaybackMediaType.url,
      fileUrl: null,
      externalUrl: 'https://example.com/$name',
    );

Future<PlaybackApplier> _pumpScreen(
  WidgetTester tester, {
  UrlViewBuilder? urlViewBuilder,
}) async {
  await tester.pumpWidget(
    CauceStreamApp(
      home: AutoPlaybackScreen(
        retryOnError: false,
        urlViewBuilder: urlViewBuilder,
      ),
    ),
  );
  await tester.pump();
  final state = tester.state<State<AutoPlaybackScreen>>(
    find.byType(AutoPlaybackScreen),
  );
  return state as PlaybackApplier;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await dotenv.load(fileName: '.env');
  });

  testWidgets('Windows + modo webview: el medio corre in-app con el '
      'contrato de carga (DesktopWebView)', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    _mockChannels();
    addTearDown(_clearChannelMocks);

    final applier = await _pumpScreen(
      tester,
      urlViewBuilder: (url, onResult) => _FakeUrlView(
        url: url,
        onLoadResult: onResult,
        outcome: true,
      ),
    );

    final future = applier.showUrl(
      Uri.parse('https://example.com/visual'),
      _mediaUrl('visual'),
      UrlDisplayMode.webview,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // La vista montada ocupa la pantalla y showUrl confirmó en
    // pantalla: Windows ya corre la web DENTRO de la app.
    expect(await future, isTrue);
    expect(find.byType(_FakeUrlView), findsOneWidget);
    final screenSize =
        tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(tester.getSize(find.byType(_FakeUrlView)), screenSize);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Linux + modo webview: el medio corre in-app con el '
      'mismo contrato de carga (DesktopWebView)', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    _mockChannels();
    addTearDown(_clearChannelMocks);

    final applier = await _pumpScreen(
      tester,
      urlViewBuilder: (url, onResult) => _FakeUrlView(
        url: url,
        onLoadResult: onResult,
        outcome: true,
      ),
    );

    final future = applier.showUrl(
      Uri.parse('https://example.com/gnu'),
      _mediaUrl('gnu'),
      UrlDisplayMode.webview,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // Linux ya NO abre el navegador del sistema: el WebView in-app
    // (WPE WebKit) vive dentro de la ventana del kiosk.
    expect(await future, isTrue);
    expect(find.byType(_FakeUrlView), findsOneWidget);
    final screenSize =
        tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(tester.getSize(find.byType(_FakeUrlView)), screenSize);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Windows + modo external: navegador del sistema, SIN '
      'Custom Tabs, y solo la dirección en pantalla', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final calls = _mockChannels();
    addTearDown(_clearChannelMocks);
    final launcher = _mockLauncher();

    final applier = await _pumpScreen(tester);

    final ok = await applier.showUrl(
      Uri.parse('https://example.com/fuera'),
      _mediaUrl('fuera'),
      UrlDisplayMode.external,
    );
    await tester.pump();

    expect(ok, isTrue);
    expect(launcher.launchedUrls.single, 'https://example.com/fuera');
    // El flujo externo de Windows no toca Custom Tabs ni keep-alive:
    // la recuperación del foco es propia de la app embebida.
    expect(calls.customTabLaunch, 0);
    expect(calls.startKeepAlive, 0);
    // En pantalla queda la dirección (navegador sin handle).
    expect(find.text('https://example.com/fuera'), findsOneWidget);
    expect(find.text('Volver a la WEB'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Linux + modo external: navegador del sistema y solo '
      'la dirección en pantalla', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final calls = _mockChannels();
    addTearDown(_clearChannelMocks);
    final launcher = _mockLauncher();

    final applier = await _pumpScreen(tester);

    final ok = await applier.showUrl(
      Uri.parse('https://example.com/tux'),
      _mediaUrl('tux'),
      UrlDisplayMode.external,
    );
    await tester.pump();

    expect(ok, isTrue);
    expect(launcher.launchedUrls.single, 'https://example.com/tux');
    // Sin Custom Tabs ni keep-alive: lo externo de escritorio es el
    // navegador del sistema, sin handle de cierre.
    expect(calls.customTabLaunch, 0);
    expect(calls.startKeepAlive, 0);
    // En pantalla queda la dirección (navegador sin handle).
    expect(find.text('https://example.com/tux'), findsOneWidget);
    // Jamás se monta el WebView in-app para un medio externo.
    expect(find.byType(DesktopWebView), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Windows + modo external: si el navegador no abre, la '
      'orden falla', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    _mockChannels();
    addTearDown(_clearChannelMocks);
    final launcher = _mockLauncher()..launchResult = false;

    final applier = await _pumpScreen(tester);

    final ok = await applier.showUrl(
      Uri.parse('https://example.com/roto'),
      _mediaUrl('roto'),
      UrlDisplayMode.external,
    );
    await tester.pump();

    expect(ok, isFalse);
    expect(launcher.launchedUrls.single, 'https://example.com/roto');
    expect(applier, isNotNull);
    debugDefaultTargetPlatformOverride = null;
  });
}
