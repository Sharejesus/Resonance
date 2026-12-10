import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers/app_providers.dart';
import '../../services/api_client.dart';

const pinRule = 'The PIN must be 6 to 12 digits.';
final _pinPattern = RegExp(r'^\d{6,12}$');

/// Shows [child] while the backend is unlocked (or has no PIN), and the PIN screen otherwise.
class LockGate extends ConsumerWidget {
  const LockGate({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(lockProvider);
    return switch (status) {
      AsyncData(:final value) when value.locked => PinScreen(retryAfter: value.retryAfter),
      // Unreachable backend: let the app open; its screens explain the connection problem.
      AsyncData() || AsyncError() => child,
      _ => const Scaffold(body: Center(child: CircularProgressIndicator())),
    };
  }
}

class PinScreen extends ConsumerStatefulWidget {
  const PinScreen({super.key, this.retryAfter = 0});

  final int retryAfter;

  @override
  ConsumerState<PinScreen> createState() => _PinScreenState();
}

class _PinScreenState extends ConsumerState<PinScreen> {
  final _pin = TextEditingController();
  final _focus = FocusNode();
  String? _error;
  bool _busy = false;
  int _wait = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _startWait(widget.retryAfter);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pin.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _startWait(int seconds) {
    _timer?.cancel();
    _wait = seconds;
    if (seconds <= 0) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _wait = _wait > 0 ? _wait - 1 : 0);
      if (_wait == 0) {
        t.cancel();
        _focus.requestFocus();
      }
    });
  }

  Future<void> _submit() async {
    final pin = _pin.text;
    if (_busy || _wait > 0 || pin.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(lockProvider.notifier).unlock(pin);
    } on ApiException catch (e) {
      if (!mounted) return;
      _pin.clear();
      setState(() => _error = e.message);
      if (e.statusCode == 429 || e.message.contains('Try again')) {
        var wait = 0;
        try {
          wait = (await ref.read(apiProvider).authStatus()).retryAfter;
        } on ApiException {
          // Keep the message; the button stays usable.
        }
        if (mounted) setState(() => _startWait(wait));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    // Ready for the next try without clicking back into the field.
    if (mounted && _wait == 0) _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final waiting = _wait > 0;
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.lock_outline, size: 56, color: theme.colorScheme.primary),
              const SizedBox(height: 16),
              Text('Resonance is locked', style: theme.textTheme.headlineSmall),
              const SizedBox(height: 8),
              Text('Enter your PIN to continue.', style: theme.textTheme.bodyMedium),
              const SizedBox(height: 24),
              TextField(
                controller: _pin,
                focusNode: _focus,
                autofocus: true,
                obscureText: true,
                enabled: !waiting,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall?.copyWith(letterSpacing: 8),
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(12)],
                decoration: InputDecoration(
                  labelText: 'PIN',
                  border: const OutlineInputBorder(),
                  errorText: _error,
                  helperText: waiting ? 'Too many wrong PINs. Try again in ${_formatWait(_wait)}.' : null,
                ),
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _busy || waiting ? null : _submit,
                  icon: _busy
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.lock_open),
                  label: const Text('Unlock'),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

String _formatWait(int seconds) {
  if (seconds < 60) return '$seconds s';
  final minutes = (seconds / 60).ceil();
  return '$minutes min';
}

/// Asks for a PIN (twice when [confirm]) and returns it, or null if cancelled.
Future<String?> askForPin(
  BuildContext context, {
  required String title,
  String label = 'PIN',
  bool confirm = false,
  String? message,
}) {
  final first = TextEditingController();
  final second = TextEditingController();
  String? error;
  return showDialog<String>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(builder: (context, setState) {
      void submit() {
        final pin = first.text;
        if (confirm && !_pinPattern.hasMatch(pin)) return setState(() => error = pinRule);
        if (confirm && pin != second.text) return setState(() => error = "The PINs don't match.");
        if (pin.isEmpty) return;
        Navigator.of(dialogContext).pop(pin);
      }

      InputDecoration deco(String text, {String? errorText}) =>
          InputDecoration(labelText: text, errorText: errorText, counterText: '');
      final formatters = [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(12)];
      return AlertDialog(
        title: Text(title),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (message != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(message)),
          TextField(
            controller: first,
            autofocus: true,
            obscureText: true,
            keyboardType: TextInputType.number,
            inputFormatters: formatters,
            decoration: deco(label, errorText: confirm ? null : error),
            onSubmitted: (_) => confirm ? null : submit(),
          ),
          if (confirm)
            TextField(
              controller: second,
              obscureText: true,
              keyboardType: TextInputType.number,
              inputFormatters: formatters,
              decoration: deco('Repeat PIN', errorText: error),
              onSubmitted: (_) => submit(),
            ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('Cancel')),
          FilledButton(onPressed: submit, child: const Text('OK')),
        ],
      );
    }),
  ).whenComplete(() {
    first.dispose();
    second.dispose();
  });
}
