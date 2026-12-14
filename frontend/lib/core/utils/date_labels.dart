/// Formateo local corto de fechas de la biblioteca.
///
/// Sin `intl`: la app corre en la LAN de la sala y las etiquetas de
/// fecha son solo presentacion, en espanol, con las abreviaturas del
/// manual de la institucion.
library;

const _months = [
  'ene.',
  'feb.',
  'mar.',
  'abr.',
  'may.',
  'jun.',
  'jul.',
  'ago.',
  'sept.',
  'oct.',
  'nov.',
  'dic.',
];

/// Fecha corta local: `19 oct. 2026`.
String shortLocalDate(DateTime date) {
  final local = date.toLocal();
  return '${local.day} ${_months[local.month - 1]} ${local.year}';
}

/// Fecha + hora local: `19 oct. 2026, 14:05`.
String localDateTime(DateTime date) {
  final local = date.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${shortLocalDate(date)}, ${two(local.hour)}:${two(local.minute)}';
}

const _weekdays = [
  'lun.',
  'mar.',
  'miérc.',
  'jue.',
  'vie.',
  'sáb.',
  'dom.',
];

/// Instante local corto con dia de semana: `vie. 11 dic., 08:00`.
///
/// Para proximas ejecuciones (encendido/apagado programado), donde el
/// ano sobra y el dia de la semana aclara mas que la fecha completa.
String shortLocalInstant(DateTime date) {
  final local = date.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${_weekdays[local.weekday - 1]} ${local.day} '
      '${_months[local.month - 1]}, ${two(local.hour)}:${two(local.minute)}';
}
