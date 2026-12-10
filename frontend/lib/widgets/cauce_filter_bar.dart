/// Barra de filtros unificada de las pestanas de administracion.
///
/// Una sola pieza contiene TODO el sistema de filtro de cada seccion:
///
/// - Lupa: al presionarla despliega el campo de busqueda (autofocus).
///   La lista filtra en vivo mientras se escribe: no hay boton de
///   buscar. La X del final limpia el texto y colapsa el campo.
/// - Filtros (badge con el numero de filtros activos): abre el panel
///   inferior con todas las opciones de la seccion
///   ([showCauceFilterSheet]). Los filtros activos quedan resumidos
///   como capsulas quitables dentro de la barra. Opcional: las
///   pantallas cuyas pastillas rapidas cubren todos sus filtros
///   ([CauceQuickFilterRow] debajo de la barra) no lo muestran.
/// - Sin recarga: refrescar es el pull / scroll-arriba del
///   RefreshIndicator de cada pantalla; aqui no existe boton de
///   refresh.
///
/// La pantalla es duena del estado (query y filtros); la barra es
/// presentacion pura.
library;

import 'package:flutter/material.dart';

import '../core/theme/cauce_colors.dart';
import '../core/theme/cauce_theme.dart';

/// Filtro activo que la barra resume como capsula quitable.
class CauceActiveFilter {
  const CauceActiveFilter({required this.label, required this.onRemove});

  final String label;
  final VoidCallback onRemove;
}

/// Pastilla rapida del encabezado: aplica (o quita) un filtro con un
/// toque. Solo icono (el significado va en [label] como tooltip y
/// etiqueta de accesibilidad): mas compacto, caben todos los filtros
/// de la pantalla. El estado lo conserva la pantalla; la pastilla
/// solo lo refleja ([selected]) y alterna al presionar.
class CauceQuickFilter {
  const CauceQuickFilter({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.iconColor,
    this.selectedColor,
  });

  final IconData icon;

  /// Tooltip y etiqueta de accesibilidad de la pastilla.
  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// Color del icono sin seleccionar (null = tono del tema).
  final Color? iconColor;

  /// Fondo cuando esta seleccionada (null = acento naranja del tema).
  final Color? selectedColor;
}

/// Fila de pastillas rapidas que se coloca bajo la barra de busqueda:
/// una sola fila (desplazamiento horizontal cuando las pastillas no
/// caben), una pastilla por filtro frecuente. Invisible cuando la
/// pantalla no la alimenta.
class CauceQuickFilterRow extends StatelessWidget {
  const CauceQuickFilterRow({super.key, required this.filters});

  final List<CauceQuickFilter> filters;

  @override
  Widget build(BuildContext context) {
    if (filters.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 40,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final filter in filters)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: _QuickFilterChip(filter: filter),
              ),
          ],
        ),
      ),
    );
  }
}

class CauceFilterBar extends StatefulWidget {
  const CauceFilterBar({
    super.key,
    required this.searchHint,
    required this.onQueryChanged,
    this.onOpenFilters,
    this.query = '',
    this.activeFilters = const [],
    this.quickFilters = const [],
  });

  /// Hint del campo de busqueda expandido.
  final String searchHint;

  /// Cada tecla: la pantalla aplica el filtro en vivo.
  final ValueChanged<String> onQueryChanged;

  /// Apertura del panel de filtros de la seccion. Nulo cuando las
  /// pastillas rapidas ya cubren todos los filtros: el boton no se
  /// muestra (la biblioteca de medios lo vive asi).
  final VoidCallback? onOpenFilters;

  /// Query vigente (duena: la pantalla). Si llega vacio tras editar,
  /// la barra colapsa de nuevo.
  final String query;

  /// Filtros activos: badge del boton Filtros y capsulas resumen.
  final List<CauceActiveFilter> activeFilters;

  /// Pastillas rapidas de primera linea (junto a la lupa): los
  /// filtros mas frecuentes de la seccion, solo icono.
  final List<CauceQuickFilter> quickFilters;

  @override
  State<CauceFilterBar> createState() => _CauceFilterBarState();
}

class _CauceFilterBarState extends State<CauceFilterBar> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.query);
  late bool _expanded = widget.query.isNotEmpty;
  final _focus = FocusNode();

  @override
  void didUpdateWidget(CauceFilterBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    // La pantalla mando un query nuevo (o limpio un filtro): sincroniza
    // el campo sin pisar lo que el usuario esta escribiendo ahora.
    if (widget.query != _controller.text) {
      _controller.text = widget.query;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _expand() {
    setState(() => _expanded = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  /// La X: limpia el buscador y colapsa el campo (salir).
  void _clearAndCollapse() {
    _controller.clear();
    widget.onQueryChanged('');
    _focus.unfocus();
    setState(() => _expanded = false);
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 52,
      child: _expanded ? _searchField() : _collapsed(),
    );
  }

  Widget _collapsed() {
    final filters = widget.activeFilters;
    final quick = widget.quickFilters;
    return Row(
      children: [
        _roundButton(
          tooltip: 'Buscar',
          icon: Icons.search,
          onTap: _expand,
        ),
        if (quick.isNotEmpty || filters.isNotEmpty) ...[
          const SizedBox(width: 8),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final quickFilter in quick)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _QuickFilterChip(filter: quickFilter),
                    ),
                  for (final filter in filters)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _ActiveFilterChip(filter: filter),
                    ),
                ],
              ),
            ),
          ),
        ],
        if (widget.onOpenFilters != null) ...[
          const SizedBox(width: 8),
          _roundButton(
            tooltip: 'Filtros',
            icon: Icons.tune,
            onTap: widget.onOpenFilters!,
            badge: filters.isEmpty ? null : filters.length,
          ),
        ],
      ],
    );
  }

  Widget _searchField() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(999),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          const Icon(
            Icons.search,
            size: 20,
            color: CauceColors.peachOnSurfaceVariant,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              controller: _controller,
              focusNode: _focus,
              autofocus: true,
              onChanged: widget.onQueryChanged,
              decoration: InputDecoration(
                hintText: widget.searchHint,
                // La pildora blanca es el limite visual: el campo jamas
                // pinta borde propio (el focusedBorder naranja del tema
                // se leeria como error dentro de la barra de filtro).
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                contentPadding: EdgeInsets.zero,
                isDense: true,
              ),
              style: const TextStyle(
                fontFamily: CauceTheme.bodyFont,
                fontSize: 15,
              ),
            ),
          ),
          // X: limpia el texto y sale del modo busqueda.
          InkWell(
            customBorder: const CircleBorder(),
            onTap: _clearAndCollapse,
            child: Tooltip(
              message: 'Limpiar y cerrar',
              child: const Padding(
                padding: EdgeInsets.all(6),
                child: Icon(
                  Icons.close,
                  size: 20,
                  color: CauceColors.peachOnSurfaceVariant,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _roundButton({
    required String tooltip,
    required IconData icon,
    required VoidCallback onTap,
    int? badge,
  }) {
    return Tooltip(
      message: tooltip,
      child: Container(
        width: 40,
        height: 40,
        decoration: const BoxDecoration(
          color: CauceColors.peachSurfaceContainer,
          shape: BoxShape.circle,
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Center(
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onTap,
                child: Icon(icon, size: 20, color: CauceColors.peachOnSurface),
              ),
            ),
            if (badge != null)
              Positioned(
                top: -2,
                right: -2,
                child: Container(
                  padding: const EdgeInsets.all(4),
                  constraints: const BoxConstraints(minWidth: 16),
                  decoration: const BoxDecoration(
                    color: CauceColors.peachPrimary,
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '$badge',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontFamily: CauceTheme.bodyFont,
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Pastilla de filtro rapido: circulo con icono. Seleccionada, se
/// pinta con el color del filtro y el icono en crema; sin seleccionar
/// queda blanca. Toque alterno (aplicar/quitar).
class _QuickFilterChip extends StatelessWidget {
  const _QuickFilterChip({required this.filter});

  final CauceQuickFilter filter;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: filter.label,
      selected: filter.selected,
      child: Tooltip(
        message: filter.label,
        child: Material(
          color: filter.selected
              ? (filter.selectedColor ?? CauceColors.peachPrimary)
              : Colors.white.withValues(alpha: 0.85),
          shape: CircleBorder(
            side: BorderSide(
              color: filter.selected
                  ? Colors.transparent
                  : Colors.black.withValues(alpha: 0.08),
            ),
          ),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: filter.onTap,
            child: SizedBox(
              width: 40,
              height: 40,
              child: Icon(
                filter.icon,
                size: 20,
                color: filter.selected
                    ? Colors.white
                    : (filter.iconColor ?? CauceColors.peachOnSurfaceVariant),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Capsula resumen de un filtro activo: etiqueta + X para quitarlo.
class _ActiveFilterChip extends StatelessWidget {
  const _ActiveFilterChip({required this.filter});

  final CauceActiveFilter filter;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      shape: const StadiumBorder(
        side: BorderSide(color: CauceColors.peachPrimary),
      ),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: filter.onRemove,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                filter.label,
                style: const TextStyle(
                  fontFamily: CauceTheme.bodyFont,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: CauceColors.peachOnSurface,
                ),
              ),
              const SizedBox(width: 4),
              const Icon(
                Icons.close,
                size: 14,
                color: CauceColors.peachOnSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Abre el panel de filtros de la seccion: sheet inferior con grupos
/// de opciones (y toggles/pickers propios de cada pantalla). Las
/// opciones aplican EN VIVO: cada callback de la pantalla muta su
/// estado con `setState` (la lista de abajo) y llama a [rebuild]
/// (el setSheetState del panel) para que resaltes y conteos se
/// refresquen. "Listo" cierra el panel.
Future<T?> showCauceFilterSheet<T>(
  BuildContext context, {
  required List<Widget> Function(VoidCallback rebuild) children,
}) {
  return showModalBottomSheet<T>(
    context: context,
    backgroundColor: CauceColors.cream,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetContext) => StatefulBuilder(
      builder: (sheetContext, setSheetState) {
      // children recibe un VoidCallback puro: con el puede rearmar el
      // contenido del panel (resaltes y conteos) sin conocer el canal.
      final content = children(() => setSheetState(() {}));
        return Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            20,
            20,
            20 + MediaQuery.paddingOf(sheetContext).bottom,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.8,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'FILTROS',
                    style: TextStyle(
                      fontFamily: CauceTheme.displayFont,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: CauceColors.maroon,
                    ),
                  ),
                  const SizedBox(height: 14),
                  ...content,
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    style: FilledButton.styleFrom(
                      backgroundColor: CauceColors.orange,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: const StadiumBorder(),
                    ),
                    child: const Text('Listo'),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

/// Opcion de un grupo de filtro del panel: valor + etiqueta + conteo.
class CauceFilterChoice<T> {
  const CauceFilterChoice(this.value, this.label, {this.count});

  final T value;
  final String label;
  final int? count;
}

/// Grupo de seleccion simple del panel de filtros: titulo + capsulas.
/// El valor "todos" de cada seccion viaja como una opcion mas (su
/// value puede ser null en genericos anulables).
class CauceFilterGroup<T> extends StatelessWidget {
  const CauceFilterGroup({
    super.key,
    required this.title,
    required this.choices,
    required this.selected,
    required this.onSelected,
  });

  final String title;
  final List<CauceFilterChoice<T>> choices;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontFamily: CauceTheme.bodyFont,
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.6,
            color: CauceColors.darkTeal,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final choice in choices)
              Material(
                color: choice.value == selected
                    ? CauceColors.peachPrimary
                    : Colors.white,
                shape: const StadiumBorder(),
                child: InkWell(
                  customBorder: const StadiumBorder(),
                  onTap: () => onSelected(choice.value),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    child: Text(
                      choice.count == null
                          ? choice.label
                          : '${choice.label} (${choice.count})',
                      style: TextStyle(
                        fontFamily: CauceTheme.displayFont,
                        fontSize: 13,
                        fontWeight: choice.value == selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: choice.value == selected
                            ? Colors.white
                            : CauceColors.peachOnSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
