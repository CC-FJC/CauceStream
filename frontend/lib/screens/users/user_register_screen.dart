/// Registro de un nuevo usuario del personal.
///
/// Misma identidad visual que Nuevo Medio y Nuevo Dispositivo:
/// pantalla completa sobre `creamSurface` con [StackHeader] compacto,
/// campos con icono y boton de guardado a ancho completo.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../controllers/users_controller.dart';
import '../../core/theme/cauce_colors.dart';
import '../../core/theme/cauce_theme.dart';
import '../../models/role.dart';
import '../../widgets/cauce_headers.dart';
import '../../widgets/organic_background.dart';

/// Pantalla de alta de un usuario del personal (Nombre, Correo, Rol y
/// PIN de 4 digitos).
class UserRegisterScreen extends StatefulWidget {
  const UserRegisterScreen({super.key});

  @override
  State<UserRegisterScreen> createState() => _UserRegisterScreenState();
}

class _UserRegisterScreenState extends State<UserRegisterScreen> {
  /// Formato minimo de correo: algo@algo.dominio, sin espacios.
  static final _emailRegex = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _pinController = TextEditingController();

  String _role = 'MEDIADOR';
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _pinController.dispose();
    super.dispose();
  }

  /// Crea la cuenta via el controlador compartido y vuelve al listado.
  /// El fallo del backend queda en pantalla (mismo patron que los
  /// otros registros); el controlador refresca la lista al exito.
  Future<void> _save() async {
    if (_saving) return;
    final name = _nameController.text.trim();
    final email = _emailController.text.trim();
    final pin = _pinController.text.trim();
    if (name.isEmpty || email.isEmpty) {
      setState(() => _error = 'Nombre y correo son obligatorios.');
      return;
    }
    if (!_emailRegex.hasMatch(email)) {
      setState(() => _error = 'El correo debe tener un formato valido '
          '(ej. usuario@dominio.com).');
      return;
    }
    if (!RegExp(r'^\d{4}$').hasMatch(pin)) {
      setState(() => _error = 'El PIN debe tener 4 digitos numericos.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final controller = context.read<UsersController>();
    final error = await controller.createUser(
      name: name,
      email: email,
      pin: pin,
      role: _role,
    );
    if (!mounted) return;
    if (error != null) {
      setState(() {
        _saving = false;
        _error = error;
      });
      return;
    }
    // El alta nacio: vuelve al listado; la lista se refresca sola via
    // el controlador compartido.
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final roles = context.watch<UsersController>().roles;
    return Scaffold(
      backgroundColor: CauceColors.creamSurface,
      body: Stack(
        children: [
          const OrganicBackground(baseColor: CauceColors.creamSurface),
          SafeArea(
            child: Column(
              children: [
                const StackHeader(
                  title: 'Nuevo\nUsuario',
                  closeInsteadOfBack: true,
                  showLogo: false,
                  titleFontSize: 16,
                  backgroundColor: CauceColors.creamSurface,
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _field(
                          controller: _nameController,
                          label: 'Nombre',
                          icon: Icons.badge,
                          hint: 'Ej. Maria Perez',
                          capitalization: TextCapitalization.words,
                          required: true,
                        ),
                        const SizedBox(height: 16),
                        _field(
                          controller: _emailController,
                          label: 'Correo',
                          icon: Icons.alternate_email,
                          hint: 'correo institucional',
                          keyboard: TextInputType.emailAddress,
                          required: true,
                        ),
                        const SizedBox(height: 16),
                        _field(
                          controller: _pinController,
                          label: 'PIN (4 digitos)',
                          icon: Icons.pin,
                          hint: 'El usuario lo teclea para desbloquear su sesion',
                          keyboard: TextInputType.number,
                          obscure: true,
                          maxLength: 4,
                          digitsOnly: true,
                          required: true,
                        ),
                        const SizedBox(height: 16),
                        const _FieldLabel(label: 'Rol', required: true),
                        const SizedBox(height: 6),
                        DropdownButtonFormField<String>(
                          initialValue:
                              roles.any((r) => r.name == _role) ? _role : null,
                          items: [
                            for (final role in roles)
                              DropdownMenuItem(
                                value: role.name,
                                child: Text(roleLabel(role.name)),
                              ),
                          ],
                          onChanged: (value) {
                            if (value != null) setState(() => _role = value);
                          },
                          decoration: const InputDecoration(
                            prefixIcon:
                                Icon(Icons.manage_accounts, size: 20),
                          ),
                        ),
                        if (_error != null) ...[
                          const SizedBox(height: 10),
                          Text(
                            _error!,
                            style: const TextStyle(
                              color: CauceColors.error,
                              fontSize: 12,
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _saving ? null : _save,
                          style: FilledButton.styleFrom(
                            backgroundColor: CauceColors.creamPrimary,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          icon: _saving
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.5,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.person_add, size: 20),
                          label: Text(
                            _saving ? 'Creando usuario...' : 'Crear Usuario',
                            style: const TextStyle(
                              fontFamily: CauceTheme.bodyFont,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Campo de texto del formulario con el estilo comun de los
  /// registros: etiqueta propia arriba y [TextField] con icono de
  /// prefijo sobre fondo creamSurface.
  Widget _field({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    String? hint,
    TextCapitalization capitalization = TextCapitalization.none,
    TextInputType? keyboard,
    bool obscure = false,
    int? maxLength,
    bool digitsOnly = false,
    bool required = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _FieldLabel(label: label, required: required),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          keyboardType: keyboard,
          obscureText: obscure,
          maxLength: maxLength,
          textCapitalization: capitalization,
          inputFormatters: [
            if (digitsOnly) FilteringTextInputFormatter.digitsOnly,
          ],
          decoration: InputDecoration(
            counterText: '',
            prefixIcon: Icon(icon, size: 20),
            hintText: hint,
          ),
        ),
      ],
    );
  }
}

/// Etiqueta de campo, copiada de Nuevo Dispositivo para compartir
/// identidad visual entre los registros.
class _FieldLabel extends StatelessWidget {
  const _FieldLabel({required this.label, this.required = false});

  final String label;
  final bool required;

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(
        text: label,
        style: const TextStyle(
          fontFamily: CauceTheme.bodyFont,
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: CauceColors.creamOnSurface,
        ),
        children: [
          if (required)
            const TextSpan(
              text: ' *',
              style: TextStyle(color: CauceColors.creamPrimary),
            ),
        ],
      ),
    );
  }
}
