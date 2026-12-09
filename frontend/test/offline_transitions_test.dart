/// Tests del diff de transiciones online->offline (pure function).
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:cauce_stream/core/disconnect/offline_transitions.dart';

void main() {
  test('linea base vacia no notifica nada (primer sondeo)', () {
    final current = {'tv-1': true, 'tv-2': false};
    expect(offlineTransitions({}, current), isEmpty);
  });

  test('transicion online->offline se detecta', () {
    final baseline = {'tv-1': true, 'tv-2': true};
    final current = {'tv-1': false, 'tv-2': true};
    expect(offlineTransitions(baseline, current), ['tv-1']);
  });

  test('lo que ya estaba desconectado no vuelve a notificar', () {
    final baseline = {'tv-1': false, 'tv-2': true};
    final current = {'tv-1': false, 'tv-2': true};
    expect(offlineTransitions(baseline, current), isEmpty);
  });

  test('flapping notifica cada desconexion real', () {
    final online = {'tv-1': true};
    final offline = {'tv-1': false};
    expect(offlineTransitions(online, offline), ['tv-1']);
    // Reconecta y vuelve a caer: la segunda caida es evento otra
    // vez.
    final onlineAgain = {'tv-1': true};
    expect(offlineTransitions(offline, onlineAgain), isEmpty);
    expect(offlineTransitions(onlineAgain, offline), ['tv-1']);
  });

  test('un dispositivo eliminado del inventario no es desconexion',
      () {
    final baseline = {'tv-1': true, 'tv-2': true};
    // tv-1 desaparece de la lista (se elimino), tv-2 se cae.
    final current = {'tv-2': false};
    expect(offlineTransitions(baseline, current), ['tv-2']);
  });

  test('varias caidas simultaneas se notifican todas', () {
    final baseline = {
      'tv-1': true,
      'tv-2': true,
      'tv-3': true,
      'totem-1': true,
    };
    final current = {
      'tv-1': false,
      'tv-2': true,
      'tv-3': false,
      'totem-1': true,
    };
    expect(
      offlineTransitions(baseline, current).toSet(),
      {'tv-1', 'tv-3'},
    );
  });
}
