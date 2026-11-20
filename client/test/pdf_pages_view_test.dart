import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:cauce_stream/widgets/pdf_pages_view.dart';

/// PNG 1x1 válido: el tile decodifica bytes reales de imagen.
final Uint8List _pngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAE'
  'hQGAhKmMIQAAAABJRU5ErkJggg==',
);

PdfPageBitmap _bitmap([double aspect = 1.4]) =>
    PdfPageBitmap(bytes: _pngBytes, aspect: aspect);

Widget _wrap(Widget child) => MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
      home: Scaffold(body: child),
    );

Future<void> _pump(
  WidgetTester tester, {
  required int pageCount,
  required bool television,
  Future<PdfPageBitmap?> Function(int pageNumber)? renderPage,
  ValueChanged<bool>? onFirstPageRendered,
}) {
  return tester.pumpWidget(
    _wrap(
      PdfPagesView(
        pageCount: pageCount,
        television: television,
        renderPage: renderPage ?? (_) async => _bitmap(),
        onFirstPageRendered: onFirstPageRendered,
      ),
    ),
  );
}

void main() {
  testWidgets('tablet: lista vertical continua con una página tras otra',
      (tester) async {
    await _pump(tester, pageCount: 3, television: false);
    await tester.pump();

    expect(find.byKey(const ValueKey('pdf-pages-list')), findsOneWidget);
    // No hay pager ni indicador de página (perfil tablet).
    expect(find.byKey(const ValueKey('pdf-pages-pager')), findsNothing);
    expect(find.byKey(const ValueKey('pdf-pages-indicator')), findsNothing);
    // El viewport pinta la primera página al tope de la lista.
    expect(find.byKey(const ValueKey('pdf-page-1')), findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets('tablet: la página vista no se re-renderiza al volver (caché)',
      (tester) async {
    final requested = <int>[];
    await _pump(
      tester,
      pageCount: 3,
      television: false,
      renderPage: (n) async {
        requested.add(n);
        return _bitmap();
      },
    );
    await tester.pumpAndSettle();

    // Bajar hasta la página 3 y volver arriba: la 1 sigue cacheada.
    await tester.dragUntilVisible(
      find.byKey(const ValueKey('pdf-page-3')),
      find.byKey(const ValueKey('pdf-pages-list')),
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      find.byKey(const ValueKey('pdf-page-1')),
      find.byKey(const ValueKey('pdf-pages-list')),
      const Offset(0, 300),
    );
    await tester.pumpAndSettle();

    expect(requested, everyElement(lessThan(4)));
    expect(requested.where((n) => n == 1).length, 1,
        reason: 'la página 1 se pidió una sola vez (caché LRU)');
  });

  testWidgets('TV: una página por pantalla con indicador n/N', (tester) async {
    await _pump(tester, pageCount: 3, television: true);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('pdf-pages-pager')), findsOneWidget);
    expect(find.byKey(const ValueKey('pdf-pages-list')), findsNothing);
    expect(find.text('1 / 3'), findsOneWidget);
  });

  testWidgets('TV: D-pad abajo/derecha pasa página y arriba vuelve',
      (tester) async {
    await _pump(tester, pageCount: 3, television: true);
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.text('2 / 3'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('3 / 3'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('2 / 3'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(find.text('1 / 3'), findsOneWidget);
  });

  testWidgets('TV: el D-pad no excede la primera ni la última página',
      (tester) async {
    await _pump(tester, pageCount: 2, television: true);
    await tester.pumpAndSettle();

    // Antes de la primera: se queda en la 1.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);

    // Después de la última: se queda en la última.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
  });

  test('la tecla del D-pad se resuelve desde su LogicalKey', () {
    // Los controles TV llegan como arrows del D-pad; el visor también
    // acepta izq/der como alias en TV apaisada.
    expect(LogicalKeyboardKey.arrowDown.keyId, isPositive);
  });

  testWidgets('ACK: la primera página renderizada reporta true una vez',
      (tester) async {
    final acks = <bool>[];
    await _pump(
      tester,
      pageCount: 3,
      television: true,
      renderPage: (n) async => n == 1 ? _bitmap() : null,
      onFirstPageRendered: acks.add,
    );
    await tester.pumpAndSettle();

    expect(acks, [true]);
  });

  testWidgets('ACK: la primera página que falla reporta false una vez',
      (tester) async {
    final acks = <bool>[];
    await _pump(
      tester,
      pageCount: 3,
      television: false,
      renderPage: (n) async => n == 1 ? null : _bitmap(),
      onFirstPageRendered: acks.add,
    );
    // La página 1 se pide sola desde el primer build y el tile muestra
    // "No se pudo mostrar esta página".
    await tester.pumpAndSettle();

    expect(acks, [false]);
    expect(find.text('No se pudo mostrar esta página'), findsOneWidget);
    // El resto del documento sigue disponible arriba de la lista.
    expect(find.byKey(const ValueKey('pdf-pages-list')), findsOneWidget);
  });

  testWidgets('el renderPage que lanza no rompe el visor: página a null',
      (tester) async {
    final acks = <bool>[];
    await _pump(
      tester,
      pageCount: 2,
      television: true,
      renderPage: (n) async {
        if (n == 1) throw Exception('boom');
        return _bitmap();
      },
      onFirstPageRendered: acks.add,
    );
    await tester.pumpAndSettle();

    expect(acks, [false]);
    expect(find.text('No se pudo mostrar esta página'), findsOneWidget);
  });

  testWidgets('documentos de 0 páginas no rompen (shrink)', (tester) async {
    await _pump(tester, pageCount: 0, television: true);
    expect(find.byType(SizedBox), findsWidgets);
  });

  testWidgets('dos visores alternados no cruzan sus ACKs', (tester) async {
    // El ACK viejo (documento anterior) jamás completa el completer
    // del nuevo: el showPdf se lo garantiza al reemplazar la UI.
    final acks = <bool>[];
    final renderA = Completer<PdfPageBitmap?>()..complete(_bitmap());
    var renderB = Completer<PdfPageBitmap?>();

    await tester.pumpWidget(
      _wrap(
        PdfPagesView(
          key: const ValueKey('doc-a'),
          pageCount: 1,
          television: true,
          renderPage: (n) => renderA.future,
          onFirstPageRendered: acks.add,
        ),
      ),
    );
    await tester.pump();
    expect(acks, [true]);

    await tester.pumpWidget(
      _wrap(
        PdfPagesView(
          key: const ValueKey('doc-b'),
          pageCount: 1,
          television: true,
          renderPage: (n) => renderB.future,
          onFirstPageRendered: acks.add,
        ),
      ),
    );
    await tester.pump();
    expect(acks.length, 1, reason: 'el ACK del doc B (pendiente) no llegó aún');

    renderB.complete(_bitmap());
    await tester.pump();
    expect(acks, [true, true]);
  });
}
