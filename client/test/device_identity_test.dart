// Pruebas de la identidad del dispositivo (device_uid). El camino
// Android se prueba con el canal nativo simulado: getDeviceUid (la
// identidad unica con sufijo de ANDROID_ID), su fallback a
// getDeviceName y el truncado al limite del backend.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:cauce_stream/services/device_identity.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('cauce_stream/device');

  /// Canal que solo responde a los metodos indicados; el resto cae en
  /// notImplemented (el mismo comportamiento del `else` nativo), que
  /// en Dart llega como MissingPluginException.
  void respond(FutureOr<Object?> Function(String method) handler) {
    TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      final answer = await handler(call.method);
      if (answer == null) {
        throw MissingPluginException();
      }
      return answer;
    });
  }

  tearDown(() {
    TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('DeviceIdentity.androidUid', () {
    test('usa la identidad unica de getDeviceUid', () async {
      respond((method) {
        if (method == 'getDeviceUid') return 'Meta Quest 3S-a7f2c1';
        return null;
      });

      final uid = await DeviceIdentity.androidUid(channel);

      // Tal cual la devuelve el nativo: sin normalizar mas alla del
      // trim (el servidor acepta espacios).
      expect(uid, 'Meta Quest 3S-a7f2c1');
    });

    test('con un dispositivo nombrado conserva su identidad actual',
        () async {
      respond((method) {
        if (method == 'getDeviceUid') return 'Tablet Sala Sur';
        return null;
      });

      expect(await DeviceIdentity.androidUid(channel), 'Tablet Sala Sur');
    });

    test('nativo viejo sin getDeviceUid: cae a getDeviceName', () async {
      respond((method) {
        if (method == 'getDeviceName') return 'SALA PANTALLA 1';
        return null;
      });

      expect(await DeviceIdentity.androidUid(channel), 'SALA PANTALLA 1');
    });

    test('canal sin ningun metodo: uid vacio (heartbeat deshabilitado)',
        () async {
      respond((method) => null);

      expect(await DeviceIdentity.androidUid(channel), '');
    });

    test('identidad en blanco del nativo: se ignora y cae al fallback',
        () async {
      var uidCalls = 0;
      respond((method) {
        if (method == 'getDeviceUid') {
          uidCalls++;
          return '   ';
        }
        if (method == 'getDeviceName') return 'SALA 1';
        return null;
      });

      expect(await DeviceIdentity.androidUid(channel), 'SALA 1');
      expect(uidCalls, 1);
    });
  });

  group('DeviceIdentity.truncate', () {
    test('dentro del limite se devuelve igual', () {
      final uid = 'Meta Quest 3S-a7f2c1';
      expect(DeviceIdentity.truncate(uid), uid);
    });

    test('recorta al limite del backend (100)', () {
      final uid = 'x' * 150;
      expect(
        DeviceIdentity.truncate(uid),
        'x' * DeviceIdentity.maxDeviceUidLength,
      );
    });
  });

  test('el limite del backend sigue siendo el del contrato', () {
    expect(DeviceIdentity.maxDeviceUidLength, 100);
  });
}
