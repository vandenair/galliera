import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/theme/app_theme.dart';
import '../../data/vault_crypto_helper.dart';
import '../../data/vault_store.dart';

/// Widget setup PIN awal (4–6 digit + konfirmasi) + tawaran biometrik.
class VaultPinSetupView extends StatefulWidget {
  const VaultPinSetupView({
    super.key,
    required this.store,
    required this.onCompleted,
  });

  final VaultStore store;
  final VoidCallback onCompleted;

  @override
  State<VaultPinSetupView> createState() => _VaultPinSetupViewState();
}

class _VaultPinSetupViewState extends State<VaultPinSetupView> {
  final TextEditingController _pinCtrl = TextEditingController();
  final TextEditingController _confirmCtrl = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _pinCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final pin = _pinCtrl.text.trim();
    final confirm = _confirmCtrl.text.trim();
    if (!VaultKeyManager.isValidPin(pin)) {
      setState(() => _error = 'PIN harus terdiri dari 4–6 digit angka.');
      return;
    }
    if (pin != confirm) {
      setState(() => _error = 'Konfirmasi PIN tidak cocok.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await widget.store.setupInitialPin(pin);
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _busy = false;
        _error = 'Gagal menyiapkan PIN Brankas.';
      });
      return;
    }

    if (widget.store.biometricAvailable) {
      final enableBio = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          icon: const Icon(Symbols.fingerprint_rounded),
          title: const Text('Aktifkan sidik jari / biometrik?'),
          content: const Text(
            'Buka Brankas Pribadi lebih cepat dengan biometrik perangkat. '
            'PIN tetap selalu tersedia sebagai cadangan.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Nanti saja'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Aktifkan'),
            ),
          ],
        ),
      );
      if (enableBio == true) {
        await widget.store.setBiometricEnabled(true);
      }
    }
    if (!mounted) return;
    setState(() => _busy = false);
    widget.onCompleted();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                ),
                child: Icon(
                  Symbols.lock_rounded,
                  size: 32,
                  color: scheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              Text('Buat PIN Brankas', style: theme.textTheme.headlineSmall),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Foto dan video di dalam Brankas dienkripsi di perangkat '
                'memakai ChaCha20-Poly1305 dan disembunyikan dari galeri.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpacing.xl),
              TextField(
                controller: _pinCtrl,
                enabled: !_busy,
                obscureText: true,
                keyboardType: TextInputType.number,
                maxLength: 6,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: 'PIN baru (4–6 digit)',
                  border: OutlineInputBorder(),
                  counterText: '',
                ),
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                controller: _confirmCtrl,
                enabled: !_busy,
                obscureText: true,
                keyboardType: TextInputType.number,
                maxLength: 6,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: 'Ulangi PIN',
                  border: const OutlineInputBorder(),
                  counterText: '',
                  errorText: _error,
                ),
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: AppSpacing.lg),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _busy ? null : _submit,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  child: _busy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2.5),
                        )
                      : const Text('Aktifkan Brankas'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Widget buka kunci Brankas (biometrik otomatis bila aktif + fallback PIN).
class VaultUnlockView extends StatefulWidget {
  const VaultUnlockView({
    super.key,
    required this.store,
    required this.onUnlocked,
    this.autoPromptBiometric = true,
  });

  final VaultStore store;
  final VoidCallback onUnlocked;
  final bool autoPromptBiometric;

  @override
  State<VaultUnlockView> createState() => _VaultUnlockViewState();
}

class _VaultUnlockViewState extends State<VaultUnlockView> {
  final TextEditingController _pinCtrl = TextEditingController();
  bool _busy = false;
  bool _triedBio = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.autoPromptBiometric && widget.store.biometricEnabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_triedBio) unawaited(_unlockBio());
      });
    }
  }

  @override
  void dispose() {
    _pinCtrl.dispose();
    super.dispose();
  }

  Future<void> _unlockBio() async {
    if (_busy || !widget.store.biometricEnabled) return;
    _triedBio = true;
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await widget.store.unlockWithBiometric();
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      widget.onUnlocked();
    }
  }

  Future<void> _unlockPin() async {
    final pin = _pinCtrl.text.trim();
    if (!VaultKeyManager.isValidPin(pin)) {
      setState(() => _error = 'Masukkan PIN 4–6 digit.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await widget.store.unlockWithPin(pin);
    if (!mounted) return;
    if (!ok) {
      _pinCtrl.clear();
      HapticFeedback.heavyImpact();
      setState(() {
        _busy = false;
        _error = 'PIN salah. Coba lagi.';
      });
      return;
    }
    setState(() => _busy = false);
    widget.onUnlocked();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hasBio = widget.store.biometricEnabled;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                ),
                child: Icon(
                  Symbols.lock_rounded,
                  size: 32,
                  color: scheme.onSecondaryContainer,
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              Text('Brankas Pribadi', style: theme.textTheme.headlineSmall),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Masukkan PIN atau gunakan biometrik untuk membuka.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpacing.xl),
              TextField(
                controller: _pinCtrl,
                enabled: !_busy,
                obscureText: true,
                keyboardType: TextInputType.number,
                maxLength: 6,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: 'PIN Brankas',
                  border: const OutlineInputBorder(),
                  counterText: '',
                  errorText: _error,
                ),
                onSubmitted: (_) => _unlockPin(),
              ),
              const SizedBox(height: AppSpacing.lg),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _busy ? null : _unlockPin,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  child: _busy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2.5),
                        )
                      : const Text('Buka Brankas'),
                ),
              ),
              if (hasBio) ...[
                const SizedBox(height: AppSpacing.md),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _unlockBio,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  icon: const Icon(Symbols.fingerprint_rounded),
                  label: const Text('Buka dengan biometrik'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// *Bottom sheet* **Ganti PIN** (hanya *re-wrap* Master Key tanpa enkripsi
/// ulang seluruh file media).
Future<bool> showChangeVaultPinSheet(
  BuildContext context, {
  required VaultStore store,
}) async {
  final saved = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => _ChangePinSheet(store: store),
  );
  return saved == true;
}

class _ChangePinSheet extends StatefulWidget {
  const _ChangePinSheet({required this.store});

  final VaultStore store;

  @override
  State<_ChangePinSheet> createState() => _ChangePinSheetState();
}

class _ChangePinSheetState extends State<_ChangePinSheet> {
  final _oldCtrl = TextEditingController();
  final _newCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _oldCtrl.dispose();
    _newCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final oldPin = _oldCtrl.text.trim();
    final newPin = _newCtrl.text.trim();
    final confirm = _confirmCtrl.text.trim();

    if (!VaultKeyManager.isValidPin(oldPin) ||
        !VaultKeyManager.isValidPin(newPin)) {
      setState(() => _error = 'PIN harus 4–6 digit angka.');
      return;
    }
    if (newPin != confirm) {
      setState(() => _error = 'Konfirmasi PIN baru tidak cocok.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await widget.store.changePin(oldPin: oldPin, newPin: newPin);
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _busy = false;
        _error = 'PIN lama tidak cocok.';
      });
      return;
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.xl,
        0,
        AppSpacing.xl,
        AppSpacing.xl + bottomInset,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Ganti PIN Brankas',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Hanya membungkus ulang kunci utama; file media tidak perlu dienkripsi ulang.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          TextField(
            controller: _oldCtrl,
            enabled: !_busy,
            obscureText: true,
            keyboardType: TextInputType.number,
            maxLength: 6,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(
              labelText: 'PIN lama',
              border: OutlineInputBorder(),
              counterText: '',
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _newCtrl,
            enabled: !_busy,
            obscureText: true,
            keyboardType: TextInputType.number,
            maxLength: 6,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(
              labelText: 'PIN baru (4–6 digit)',
              border: OutlineInputBorder(),
              counterText: '',
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _confirmCtrl,
            enabled: !_busy,
            obscureText: true,
            keyboardType: TextInputType.number,
            maxLength: 6,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              labelText: 'Ulangi PIN baru',
              border: const OutlineInputBorder(),
              counterText: '',
              errorText: _error,
            ),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: AppSpacing.lg),
          FilledButton(
            onPressed: _busy ? null : _submit,
            style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
            child: _busy
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  )
                : const Text('Simpan PIN baru'),
          ),
        ],
      ),
    );
  }
}
