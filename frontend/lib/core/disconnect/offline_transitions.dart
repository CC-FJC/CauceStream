/// Deteccion pura de transiciones online->offline del inventario.
///
/// Funcion sin dependencias (testeable sin plugins): recibe dos
/// snapshots `{device_uid: isOnline}` y devuelve los uids que
/// estaban conectados y pasaron a desconectados. Un uid que
/// desaparece de la lista NO cuenta (se elimino del inventario,
/// no se cayo) y la primera comparacion contra una linea base
/// vacia no notifica nada: lo que ya estaba desconectado al
/// arrancar el detector no es un evento.
library;

/// Uids con transicion online -> offline entre [baseline] y
/// [current]. Solo cuentan los presentes en ambos snapshots.
Iterable<String> offlineTransitions(
  Map<String, bool> baseline,
  Map<String, bool> current,
) sync* {
  for (final entry in baseline.entries) {
    if (!entry.value) continue;
    if (current[entry.key] == false) yield entry.key;
  }
}
