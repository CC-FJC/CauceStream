/// Modal de conexion con el servidor Cauce: rutas Nombre -> URL.
///
/// No son servidores distintos sino rutas de conexion al MISMO
/// servidor Cauce por redes diferentes (red de la sala, Tailscale,
/// tunel...). Lista las rutas registradas en el dispositivo con una
/// pastilla de estado EN VIVO (la misma informacion que el badge
/// LAN) al pie, encima del boton de alta, para ver al conmutar si el
/// destino responde. Cada ruta se usa al tocarla; editar y eliminar
/// viven en el menu desplegable de la fila, y eliminar exige
/// confirmar el PIN de una cuenta real (verificado contra el
/// backend, sin cambios en el). Toda la gestion del directorio es
/// local ([ServerDirectory]). Se abre desde la pastilla [LanBadge]
/// del login y de los encabezados.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/config/server_endpoint.dart';
import '../core/theme/cauce_colors.dart';
import '../core/theme/cauce_theme.dart';
import '../session/server_directory.dart';
import '../session/session_controller.dart';
import 'identity_widgets.dart';

/// Abre el modal del directorio. Sin provider de [ServerDirectory] en
/// el arbol (previews, pruebas aisladas) no hace nada: la pastilla
/// queda informativa.
Future<void> showServerDirectorySheet(BuildContext context) async {
  final directory = context.read<ServerDirectory?>();
  if (directory == null) return;
  await showDialog<void>(
    context: context,
    builder: (_) => ServerDirectorySheet(
      directory: directory,
      session: context.read<SessionController?>(),
    ),
  );
}

class ServerDirectorySheet extends StatefulWidget {
  const ServerDirectorySheet({super.key, required this.directory, this.session});

  final ServerDirectory directory;

  /// Sesion de la app: verifica el PIN antes de eliminar. Null solo
  /// en harnesses de prueba sin providers.
  final SessionController? session;

  @override
  State<ServerDirectorySheet> createState() => _ServerDirectorySheetState();
}

enum _Mode { list, add, edit }

class _ServerDirectorySheetState extends State<ServerDirectorySheet> {
  _Mode _mode = _Mode.list;
  ServerEndpoint? _editing;

  final _nameController = TextEditingController();
  final _urlController = TextEditingController();
  String? _formError;

  @override
  void dispose() {
    _nameController.dispose();
    _urlController.dispose();
    super.dispose();
  }

  void _startAdd() {
    setState(() {
      _mode = _Mode.add;
      _editing = null;
      _formError = null;
      _nameController.clear();
      _urlController.clear();
    });
  }

  void _startEdit(ServerEndpoint endpoint) {
    setState(() {
      _mode = _Mode.edit;
      _editing = endpoint;
      _formError = null;
      _nameController.text = endpoint.name;
      _urlController.text = endpoint.url;
    });
  }

  void _closeEdition() {
    setState(() {
      _mode = _Mode.list;
      _editing = null;
      _formError = null;
    });
  }

  void _snack(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _confirmEdition() async {
    final rawName = _nameController.text.trim();
    final rawUrl = _urlController.text;
    final wasEditing = _editing != null;

    final nameFail = ServerEndpoint.nameError(rawName);
    if (nameFail != null) {
      setState(() => _formError = nameFail);
      return;
    }
    final urlFail = ServerEndpoint.urlError(rawUrl);
    if (urlFail != null) {
      setState(() => _formError = urlFail);
      return;
    }
    if (widget.directory.hasName(rawName, excludeId: _editing?.id)) {
      setState(() => _formError = 'Ya existe una ruta con ese nombre.');
      return;
    }

    try {
      final id = _editing?.id;
      if (id == null) {
        await widget.directory.add(name: rawName, url: rawUrl);
      } else {
        await widget.directory.edit(id, name: rawName, url: rawUrl);
      }
    } on FormatException catch (e) {
      if (mounted) setState(() => _formError = e.message);
      return;
    } on StateError catch (e) {
      if (mounted) setState(() => _formError = e.message);
      return;
    }
    if (!mounted) return;
    setState(() {
      _mode = _Mode.list;
      _editing = null;
      _formError = null;
    });
    _snack(
      wasEditing
          ? 'Ruta $rawName actualizada.'
          : 'Ruta $rawName agregada.',
    );
  }

  Future<void> _activate(ServerEndpoint endpoint) async {
    if (endpoint.id == widget.directory.activeId) return;
    try {
      await widget.directory.activate(endpoint.id);
    } on StateError {
      return;
    }
    if (!mounted) return;
    _snack('Ruta activa: ${endpoint.name}.');
  }

  /// Eliminar exige confirmacion con el PIN de una cuenta real:
  /// la pastilla en vivo avisa si el servidor activo no responde.
  Future<void> _delete(ServerEndpoint endpoint) async {
    if (endpoint.id == widget.directory.activeId) {
      _snack('Activa otra ruta antes de eliminar esta.');
      return;
    }
    final session = widget.session;
    if (session == null) {
      _snack('No se pudo verificar el PIN: sesion no disponible.');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => _PinConfirmDialog(
        session: session,
        serverName: endpoint.name,
        accountEmail: session.user?.email ?? session.email ?? '',
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.directory.remove(endpoint.id);
    } on StateError catch (e) {
      if (mounted) _snack(e.message);
      return;
    }
    if (!mounted) return;
    _snack('Ruta ${endpoint.name} eliminada.');
  }

  String get _title {
    if (_mode == _Mode.list) return 'RUTAS DE CONEXION';
    return _mode == _Mode.edit ? 'EDITAR RUTA' : 'NUEVA RUTA';
  }

  @override
  Widget build(BuildContext context) {
    final editing = _mode != _Mode.list;
    // Oyente del directorio: el check de "activo" y la lista se
    // refrescan solos ante cualquier cambio (activacion, borrado...).
    return ListenableBuilder(
      listenable: widget.directory,
      builder: (context, _) {
        return AlertDialog(
          backgroundColor: CauceColors.cream,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          // X en la esquina superior izquierda y titulo debajo, con
          // todo el ancho disponible: el titulo deja de competir por
          // espacio con la X y la pastilla.
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: IconButton(
                  tooltip: 'Cerrar',
                  onPressed: () => Navigator.of(context).pop(),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  icon: const Icon(
                    Icons.close,
                    size: 22,
                    color: CauceColors.maroon,
                  ),
                ),
              ),
              Text(
                _title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontFamily: CauceTheme.displayFont,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: CauceColors.maroon,
                ),
              ),
            ],
          ),
          content: editing ? _formContent() : _listContent(),
          actions: editing
              ? [
                  TextButton(
                    onPressed: _closeEdition,
                    child: const Text(
                      'Cancelar',
                      style: TextStyle(color: CauceColors.darkTeal),
                    ),
                  ),
                  FilledButton(
                    onPressed: _confirmEdition,
                    style: FilledButton.styleFrom(
                      backgroundColor: CauceColors.orange,
                    ),
                    child: const Text('Guardar'),
                  ),
                ]
              : [
                  // Estado del servidor activo en vivo, al pie y
                  // centrado, justo encima del boton de alta: al
                  // conmutar de ruta se ve en el acto si el destino
                  // responde.
                  SizedBox(
                    width: double.maxFinite,
                    child: Column(
                      children: [
                        const ServerStatusPill(),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: _startAdd,
                          style: FilledButton.styleFrom(
                            backgroundColor: CauceColors.orange,
                          ),
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('Añadir ruta'),
                        ),
                      ],
                    ),
                  ),
                ],
        );
      },
    );
  }

  Widget _listContent() {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420, maxHeight: 340),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Text(
                'Todas las rutas llevan al mismo servidor Cauce. Toca '
                'una para usarla; la pastilla indica en vivo si responde.',
                style: TextStyle(
                  fontFamily: CauceTheme.bodyFont,
                  fontSize: 11,
                  color: CauceColors.brown,
                ),
              ),
            ),
            for (final endpoint in widget.directory.endpoints)
              _entryTile(endpoint),
          ],
        ),
      ),
    );
  }

  /// Fila del par: nombre + direccion + marca de activo. Editar y
  /// eliminar viven en el menu desplegable para dejar la vista
  /// principal sola y seleccionable.
  Widget _entryTile(ServerEndpoint endpoint) {
    final active = endpoint.id == widget.directory.activeId;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: CauceColors.creamLight,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _activate(endpoint),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        endpoint.name,
                        style: const TextStyle(
                          fontFamily: CauceTheme.bodyFont,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: CauceColors.darkTeal,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        endpoint.url,
                        style: TextStyle(
                          fontFamily: CauceTheme.bodyFont,
                          fontSize: 11,
                          color: CauceColors.brown.withValues(alpha: 0.75),
                        ),
                      ),
                    ],
                  ),
                ),
                Tooltip(
                  message: active ? 'Ruta en uso' : 'Usar esta ruta',
                  child: Icon(
                    active ? Icons.check_circle : Icons.circle_outlined,
                    size: 18,
                    color: active
                        ? CauceColors.success
                        : CauceColors.brown.withValues(alpha: 0.4),
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Opciones',
                  icon: Icon(
                    Icons.more_vert,
                    size: 22,
                    color: CauceColors.brown.withValues(alpha: 0.7),
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  onSelected: (action) {
                    if (action == 'edit') _startEdit(endpoint);
                    if (action == 'delete') _delete(endpoint);
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'edit',
                      child: Row(
                        children: [
                          Icon(Icons.edit_outlined,
                              size: 18, color: CauceColors.darkTeal),
                          SizedBox(width: 10),
                          Text('Editar'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'delete',
                      child: Row(
                        children: [
                          Icon(Icons.delete_outline,
                              size: 18, color: CauceColors.maroon),
                          SizedBox(width: 10),
                          Text('Eliminar'),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _formContent() {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _label('NOMBRE'),
          const SizedBox(height: 6),
          TextField(
            controller: _nameController,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(
              hintText: 'p. ej. Tailscale',
              filled: true,
              fillColor: CauceColors.cream.withValues(alpha: 0.6),
            ),
            style: const TextStyle(
              fontFamily: CauceTheme.bodyFont,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 12),
          _label('DIRECCION'),
          const SizedBox(height: 6),
          TextField(
            controller: _urlController,
            keyboardType: TextInputType.url,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _confirmEdition(),
            decoration: InputDecoration(
              hintText: 'ej. 100.126.206.87:8800',
              filled: true,
              fillColor: CauceColors.cream.withValues(alpha: 0.6),
            ),
            style: const TextStyle(
              fontFamily: CauceTheme.bodyFont,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Sin esquema http:// o https:// se usa http://.',
            style: TextStyle(
              fontFamily: CauceTheme.bodyFont,
              fontSize: 10,
              color: CauceColors.brown.withValues(alpha: 0.6),
            ),
          ),
          if (_formError != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                _formError!,
                style: const TextStyle(
                  fontFamily: CauceTheme.bodyFont,
                  fontSize: 12,
                  color: CauceColors.error,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _label(String text) {
    return Text(
      text,
      style: const TextStyle(
        fontFamily: CauceTheme.bodyFont,
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.6,
        color: CauceColors.darkTeal,
      ),
    );
  }
}

/// Confirmacion con PIN para eliminar un servidor: verifica las
/// credenciales reales contra el login del backend (el token
/// resultante se descarta; la sesion vigente no cambia). La cuenta
/// se precarga con la sesion vigente o el correo recordado.
class _PinConfirmDialog extends StatefulWidget {
  const _PinConfirmDialog({
    required this.session,
    required this.serverName,
    required this.accountEmail,
  });

  final SessionController session;
  final String serverName;
  final String accountEmail;

  @override
  State<_PinConfirmDialog> createState() => _PinConfirmDialogState();
}

class _PinConfirmDialogState extends State<_PinConfirmDialog> {
  late final TextEditingController _emailController =
      TextEditingController(text: widget.accountEmail);
  final _pinController = TextEditingController();
  String? _error;
  bool _verifying = false;

  @override
  void dispose() {
    _emailController.dispose();
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    if (_verifying) return;
    final email = _emailController.text.trim();
    final pin = _pinController.text.trim();
    if (email.isEmpty ||
        !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email) ||
        !RegExp(r'^\d{4}$').hasMatch(pin)) {
      setState(() => _error = 'Ingresa el correo y el PIN de 4 digitos.');
      return;
    }
    setState(() {
      _verifying = true;
      _error = null;
    });
    final error = await widget.session.verifyPin(email: email, pin: pin);
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _verifying = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: CauceColors.cream,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: const Text(
        'ELIMINAR RUTA',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontFamily: CauceTheme.displayFont,
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: CauceColors.maroon,
        ),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              "Para eliminar '${widget.serverName}' confirma con el PIN "
              'de una cuenta del servidor Cauce.',
              style: const TextStyle(
                fontFamily: CauceTheme.bodyFont,
                fontSize: 12,
                color: CauceColors.brown,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'CORREO',
              style: const TextStyle(
                fontFamily: CauceTheme.bodyFont,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
                color: CauceColors.darkTeal,
              ),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _emailController,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              decoration: InputDecoration(
                hintText: 'correo institucional',
                filled: true,
                fillColor: CauceColors.cream.withValues(alpha: 0.6),
              ),
              style: const TextStyle(
                fontFamily: CauceTheme.bodyFont,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'PIN',
              style: const TextStyle(
                fontFamily: CauceTheme.bodyFont,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
                color: CauceColors.darkTeal,
              ),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _pinController,
              keyboardType: TextInputType.number,
              obscureText: true,
              maxLength: 4,
              autofocus: true,
              decoration: InputDecoration(
                counterText: '',
                filled: true,
                fillColor: CauceColors.cream.withValues(alpha: 0.6),
              ),
              style: const TextStyle(
                fontFamily: CauceTheme.bodyFont,
                fontSize: 13,
              ),
              onSubmitted: (_) => _verify(),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  _error!,
                  style: const TextStyle(
                    fontFamily: CauceTheme.bodyFont,
                    fontSize: 12,
                    color: CauceColors.error,
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text(
            'Cancelar',
            style: TextStyle(color: CauceColors.darkTeal),
          ),
        ),
        FilledButton.icon(
          onPressed: _verifying ? null : _verify,
          style: FilledButton.styleFrom(
            backgroundColor: CauceColors.maroon,
            disabledBackgroundColor: CauceColors.maroon.withValues(alpha: 0.6),
          ),
          icon: _verifying
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation(Colors.white),
                  ),
                )
              : const Icon(Icons.delete_outline, size: 18),
          label: const Text('Eliminar'),
        ),
      ],
    );
  }
}
