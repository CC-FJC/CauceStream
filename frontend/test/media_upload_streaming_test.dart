/// Tests de la subida por streaming desde disco: progreso real por
/// chunks, cancelacion con cliente dedicado y timeout escalado por
/// tamano.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:cauce_stream/core/network/api_client.dart';
import 'package:cauce_stream/core/network/api_exception.dart';
import 'package:cauce_stream/services/media_service.dart';

http.Response _createdMedia() => http.Response(
      jsonEncode({
        'id': 1,
        'name': 'clip.mp4',
        'media_type': 'video',
        'mime_type': 'video/mp4',
        'file_size': 1024,
        'storage_key': 'videos/1.mp4',
        'external_url': null,
        'created_at': '2026-10-19T14:00:00Z',
        'updated_at': '2026-10-19T14:00:00Z',
      }),
      201,
      headers: {'content-type': 'application/json'},
    );

ApiClient _api(http.Client client) =>
    ApiClient(baseUrl: 'http://10.15.1.150:8000/api', client: client);

/// Archivo temporal real: la subida streamea desde disco.
Future<File> _tempFile(int bytes) async {
  final dir = await Directory.systemTemp.createTemp('cauce_upload');
  addTearDown(() => dir.delete(recursive: true));
  final file = File('${dir.path}${Platform.pathSeparator}clip.mp4');
  await file.writeAsBytes(List<int>.filled(bytes, 7));
  return file;
}

/// Cliente que deja el envio colgado hasta que se cierra: simula un
/// socket en plena transferencia.
class _HangingClient extends http.BaseClient {
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    while (!closed) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    throw http.ClientException('Client was closed', request.url);
  }

  @override
  void close() {
    closed = true;
  }
}

void main() {
  test(
      'onProgress dispara por chunks: varios ticks monotonos hasta el '
      'total (no un salto 0->100)', () async {
    final client = MockClient((request) async => _createdMedia());
    final service = MediaService(
      client: _api(client),
      uploadClientFactory: () => client,
    );
    // 1 MB: multiple chunks de lectura de disco.
    final file = await _tempFile(1024 * 1024);

    final ticks = <(int, int)>[];
    final media = await service.uploadFile(
      filePath: file.path,
      filename: 'clip.mp4',
      mediaType: 'video',
      onProgress: (sent, total) => ticks.add((sent, total)),
    );

    expect(media.id, 1);
    expect(
      ticks.length,
      greaterThan(1),
      reason: 'el troceado del streaming debe dar progreso real, '
          'no un unico tick con el archivo entero',
    );
    var lastSent = 0;
    for (final (sent, total) in ticks) {
      expect(sent, greaterThan(lastSent), reason: 'el avance es monótono');
      expect(sent <= total, isTrue);
      lastSent = sent;
    }
    // El ultimo tick cierra exacto con el total del cuerpo.
    expect(ticks.last.$1, ticks.last.$2);
  });

  test('cancelUpload aborta el envio cerrando el cliente dedicado',
      () async {
    final hanging = _HangingClient();
    final service = MediaService(
      client: _api(hanging),
      uploadClientFactory: () => hanging,
    );
    final file = await _tempFile(1024);

    final future = service.uploadFile(
      filePath: file.path,
      filename: 'clip.mp4',
      mediaType: 'video',
    );
    // Deja que el envio arranque antes de abortarlo.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    service.cancelUpload();

    await expectLater(
      future,
      throwsA(isA<ApiException>()
          .having((e) => e.kind, 'kind', ApiErrorKind.network)),
    );
    expect(hanging.closed, isTrue);
  });

  test('el timeout de subida escala con el tamano del archivo', () {
    // Piso: archivos chicos usan el margen normal.
    expect(ApiClient.uploadTimeoutFor(0), const Duration(seconds: 120));
    // 200 MB: piso + 400 s a tasa lenta garantizada (512 KB/s).
    final big = ApiClient.uploadTimeoutFor(200 * 1024 * 1024);
    expect(big.inSeconds, greaterThanOrEqualTo(520));
  });
}
