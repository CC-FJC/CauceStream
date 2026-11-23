/// Widgets de identidad compartidos: badge LAN, chips de estado.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../controllers/connectivity_controller.dart';
import '../core/config/api_config.dart';
import '../core/theme/cauce_colors.dart';
import '../core/theme/cauce_theme.dart';
import 'server_directory_sheet.dart';

/// Palabras que puede mostrar [LanBadge] en su etiqueta; la mas ancha
/// fija el ancho del texto para que la pastilla nunca cambie de tamano
/// al alternar de estado. [DeviceConnectionStatus] la reutiliza para
/// calcular el centro de la pastilla en el encabezado.
const List<String> lanBadgeLabelWords = [
  'Servidor',
  'Activo',
  'Apagado',
  'Inaccesible',
  'Comprobando',
];

/// Badge LAN de los encabezados y del login: refleja si la app puede
/// hablar con el servidor Cauce (sondeo del endpoint de salud).
/// Distingue activo, apagado (el host respondio pero no la API) y
/// red inaccesible (nadie respondio). Sin provider de
/// conectividad en el arbol (tests/preview) queda en estado neutro.
/// Compacto y sin IPs ni errores tecnicos en pantalla.
///
/// Es un boton: abre el directorio de servidores (pares Nombre ->
/// IP) para activar la ruta al backend (LAN, Tailscale...) sin
/// recompilar. Sin provider de ServerDirectory (tests/preview) el
/// tap no hace nada y queda informativo.
class LanBadge extends StatelessWidget {
  const LanBadge({
    super.key,
    this.compact = false,
    this.backgroundColor,
    this.foregroundColor,
  });

  final bool compact;
  final Color? backgroundColor;
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) {
    final status =
        context.watch<ConnectivityController?>()?.status ?? LanStatus.checking;
    return Semantics(
      label: lanBadgeSemantics(status),
      button: true,
      // Tooltip con la URL activa del servidor: si el badge dice
      // "Apagado" o "Red Inaccesible", aqui se confirma a que
      // direccion se sondea.
      child: Tooltip(
        message: 'Servidor: ${ApiConfig.activeServerUrl}',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => showServerDirectorySheet(context),
          child: _LanBadgeView(
            status: status,
            compact: compact,
            backgroundColor: backgroundColor,
            foregroundColor: foregroundColor,
          ),
        ),
      ),
    );
  }
}

/// Pastilla NO interactiva con el estado del servidor activo, en
/// vivo: la usa el modal del directorio para mostrar si el destino
/// responde a medida que se conmuta entre servidores.
class ServerStatusPill extends StatelessWidget {
  const ServerStatusPill({super.key, this.compact = true});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final status =
        context.watch<ConnectivityController?>()?.status ?? LanStatus.checking;
    return Semantics(
      label: lanBadgeSemantics(status),
      child: Tooltip(
        message: 'Servidor: ${ApiConfig.activeServerUrl}',
        child: _LanBadgeView(status: status, compact: compact),
      ),
    );
  }
}

/// Etiqueta de accesibilidad del estado del badge/pastilla.
String lanBadgeSemantics(LanStatus status) => switch (status) {
      LanStatus.active => 'Servidor Cauce activo',
      LanStatus.off => 'Servidor Cauce apagado',
      LanStatus.unreachable => 'Red local inaccesible con el servidor Cauce',
      LanStatus.checking => 'Comprobando el servidor Cauce',
    };

/// Visual compartido por [LanBadge] (tappable) y [ServerStatusPill]
/// (estatica): punto pulsante de color + etiqueta de ancho fijo para
/// que la pastilla nunca cambie de tamano al alternar de estado.
class _LanBadgeView extends StatelessWidget {
  const _LanBadgeView({
    required this.status,
    required this.compact,
    this.backgroundColor,
    this.foregroundColor,
  });

  final LanStatus status;
  final bool compact;
  final Color? backgroundColor;
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) {
    final (dotColor, label) = switch (status) {
      LanStatus.active => (CauceColors.success, 'Servidor\nActivo'),
      LanStatus.off => (CauceColors.error, 'Servidor\nApagado'),
      LanStatus.unreachable => (CauceColors.brown, 'Red\nInaccesible'),
      LanStatus.checking => (CauceColors.peachSecondary, 'Comprobando'),
    };
    final style = TextStyle(
      fontFamily: CauceTheme.bodyFont,
      fontSize: compact ? 10 : 11,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.4,
      height: 1.2,
      color: foregroundColor ?? CauceColors.darkTeal,
    );
    // Ancho fijo: el badge nunca cambia de tamano al alternar entre
    // sus estados, asi ni el badge ni el avatar del encabezado se
    // mueven de posicion. Se mide la palabra mas ancha de
    // [lanBadgeLabelWords] con el escalado de texto vigente.
    final textScaler = MediaQuery.textScalerOf(context);
    var labelWidth = 0.0;
    for (final word in lanBadgeLabelWords) {
      final painter = TextPainter(
        text: TextSpan(text: word, style: style),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
      )..layout();
      if (painter.width > labelWidth) labelWidth = painter.width;
    }
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 10 : 12,
        vertical: 4,
      ),
      decoration: BoxDecoration(
        color: backgroundColor ?? Colors.white.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: CauceColors.brown.withValues(alpha: 0.10),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _PulsingDot(color: dotColor, size: 7),
          const SizedBox(width: 6),
          SizedBox(
            width: labelWidth,
            child: Text(label, textAlign: TextAlign.center, style: style),
          ),
        ],
      ),
    );
  }
}

class _PulsingDot extends StatefulWidget {
  const _PulsingDot({required this.color, this.size = 8});

  final Color color;
  final double size;

  @override
  State<_PulsingDot> createState() => _PulsingDotState();
}

class _PulsingDotState extends State<_PulsingDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 0.35, end: 1).animate(_controller),
      child: Container(
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
      ),
    );
  }
}

/// Estados operativos de dispositivos/mostrados en tarjetas.
enum CauceStatus { online, alert, offline, active }

/// Chip de estado con punto de color, usado en las pantallas visuales.
class StatusChip extends StatelessWidget {
  const StatusChip({super.key, required this.status, required this.label});

  final CauceStatus status;
  final String label;

  @override
  Widget build(BuildContext context) {
    final (fg, bg) = switch (status) {
      CauceStatus.online => (CauceColors.teal, Colors.white),
      CauceStatus.alert => (
        const Color(0xFF8A5A00),
        CauceColors.peachSurfaceContainerHighest,
      ),
      CauceStatus.offline => (
        CauceColors.maroon,
        CauceColors.peachErrorContainer,
      ),
      CauceStatus.active => (CauceColors.darkTeal, Colors.white),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _PulsingDot(color: fg, size: 7),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontFamily: CauceTheme.bodyFont,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}
