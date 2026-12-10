import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/collections.dart';
import '../../providers/app_providers.dart';
import '../../providers/library_providers.dart';
import '../../widgets/common.dart';
import '../../widgets/track_actions.dart';
import '../library/downloads_screen.dart';
import '../lock/lock_screen.dart';

const disclaimerText =
    'Resonance is a personal-use player. You are responsible for ensuring you have the right to access the content you play.';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  Future<void> _update(BuildContext context, WidgetRef ref, Map<String, Object?> changes) =>
      runAction(context, () async {
        await ref.read(apiProvider).updateSettings(changes);
        ref.invalidate(serverSettingsProvider);
      });

  Future<void> _editBackend(BuildContext context, WidgetRef ref) async {
    final config = ref.read(backendConfigProvider);
    final url = TextEditingController(text: config.url);
    final token = TextEditingController(text: config.token);
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Backend connection'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: url, decoration: const InputDecoration(labelText: 'Address', hintText: 'http://127.0.0.1:8090')),
          TextField(
            controller: token,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Access token (optional)', helperText: 'Set when RESONANCE_TOKEN is used'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('Save')),
        ],
      ),
    );
    if (saved == true) {
      await ref.read(backendConfigProvider.notifier).update(url: url.text, token: token.text);
      final ok = await ref.read(apiProvider).health();
      if (context.mounted) showMessage(context, ok ? 'Connected' : "Can't reach the backend at that address.");
    }
    url.dispose();
    token.dispose();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(serverSettingsProvider);
    final backend = ref.watch(backendConfigProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(children: [
        const SectionHeader(title: 'Connection'),
        ListTile(
          leading: const Icon(Icons.dns_outlined),
          title: const Text('Backend address'),
          subtitle: Text(backend.url),
          onTap: () => _editBackend(context, ref),
        ),
        const _SecuritySection(),
        AsyncView(
          value: settings,
          onRetry: () => ref.invalidate(serverSettingsProvider),
          builder: (s) => _ServerSettings(settings: s, onChange: (changes) => _update(context, ref, changes)),
        ),
        const SectionHeader(title: 'Storage'),
        ListTile(
          leading: const Icon(Icons.sd_storage_outlined),
          title: const Text('Manage storage'),
          subtitle: const Text('Downloads and play cache'),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DownloadsScreen())),
        ),
        const SectionHeader(title: 'Your data'),
        ListTile(
          leading: const Icon(Icons.ios_share),
          title: const Text('Export data'),
          subtitle: const Text('Playlists, sources list, likes and history as a .zip (no audio)'),
          onTap: () async {
            final api = ref.read(apiProvider);
            final link = api.token.isEmpty ? api.exportUrl : '${api.exportUrl}?token=${Uri.encodeQueryComponent(api.token)}';
            await Clipboard.setData(ClipboardData(text: link));
            if (context.mounted) showMessage(context, 'Export link copied. Open it in a browser on this device.');
          },
        ),
        const SectionHeader(title: 'About'),
        const ListTile(leading: Icon(Icons.info_outline), title: Text('Resonance 1.0'), subtitle: Text(disclaimerText)),
        const SizedBox(height: 32),
      ]),
    );
  }
}

class _ServerSettings extends StatelessWidget {
  const _ServerSettings({required this.settings, required this.onChange});

  final ServerSettings settings;
  final void Function(Map<String, Object?> changes) onChange;

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SectionHeader(title: 'Audio'),
      RadioGroup<String>(
        groupValue: settings.audioQuality,
        onChanged: (v) => onChange({'audio_quality': v}),
        child: const Column(children: [
          RadioListTile(value: 'mp3_320', title: Text('MP3 320 kbps downloads'), subtitle: Text('Converted with ffmpeg when available')),
          RadioListTile(value: 'best', title: Text('Best available, original format'), subtitle: Text('No conversion; usually smaller')),
        ]),
      ),
      SwitchListTile(
        value: settings.cacheEnabled,
        title: const Text('Cache while playing'),
        subtitle: Text('Keep up to ${settings.cacheLimitMb} MB of recent audio on this device for instant replays'),
        onChanged: (v) => onChange({'cache_enabled': v}),
      ),
      ListTile(
        title: const Text('Cache size limit'),
        subtitle: Slider(
          value: settings.cacheLimitMb.clamp(256, 20480).toDouble(),
          min: 256,
          max: 20480,
          divisions: 79,
          label: '${settings.cacheLimitMb} MB',
          onChanged: settings.cacheEnabled ? (_) {} : null,
          onChangeEnd: (v) => onChange({'cache_limit_mb': v.round()}),
        ),
      ),
      SwitchListTile(
        value: settings.catboxEnabled,
        title: const Text('Encrypted cloud backup'),
        subtitle: const Text('Back up played audio to catbox.moe, encrypted with a key that never leaves this '
            'device, so evicted tracks replay without re-downloading. Nobody else can play the uploads.'),
        onChanged: (v) => onChange({'catbox_enabled': v}),
      ),
      ListTile(
        enabled: settings.catboxEnabled,
        leading: const Icon(Icons.key_outlined),
        title: const Text('Catbox account (optional)'),
        subtitle: Text(settings.catboxUserhash.isNotEmpty
            ? 'Uploading with your account hash. Long-press to clear.'
            : 'Anonymous uploads. Add your account hash if catbox refuses them.'),
        onTap: () async {
          final value = await promptForText(
            context,
            title: 'Catbox account hash',
            label: 'Userhash from your catbox.moe account page',
            initial: settings.catboxUserhash,
          );
          if (value != null) onChange({'catbox_userhash': value.trim()});
        },
        onLongPress: () => onChange({'catbox_userhash': ''}),
      ),
      const SectionHeader(title: 'Podcasts'),
      SwitchListTile(
        value: settings.checkNewEpisodesOnOpen,
        title: const Text('Check for new episodes on open'),
        onChanged: (v) => onChange({'check_new_episodes_on_open': v}),
      ),
      const SectionHeader(title: 'Troubleshooting'),
      ListTile(
        leading: const Icon(Icons.cookie_outlined),
        title: const Text('Sign-in cookies for blocked videos'),
        subtitle: Text(settings.cookiesFromBrowser.isNotEmpty
            ? 'Using cookies from ${settings.cookiesFromBrowser}'
            : settings.cookiesFile.isNotEmpty
                ? 'Using ${settings.cookiesFile}'
                : 'Only needed if tracks fail with "confirm you are not a bot". Long-press to clear.'),
        onTap: () async {
          final value = await promptForText(
            context,
            title: 'Browser to read cookies from',
            label: 'Browser name, e.g. firefox or chrome',
            initial: settings.cookiesFromBrowser,
          );
          if (value != null) onChange({'cookies_from_browser': value});
        },
        onLongPress: () => onChange({'cookies_from_browser': '', 'cookies_file': ''}),
      ),
    ]);
  }
}

/// PIN lock and home-network access.
class _SecuritySection extends ConsumerWidget {
  const _SecuritySection();

  Future<void> _setUp(BuildContext context, WidgetRef ref) async {
    final pin = await askForPin(
      context,
      title: 'Set up a website PIN',
      confirm: true,
      message: 'The website will ask for this PIN every time it is opened in a browser. '
          'The desktop app on this computer never asks. $pinRule',
    );
    if (pin == null || !context.mounted) return;
    await runAction(context, () => ref.read(lockProvider.notifier).setUp(pin), success: 'The website is now PIN-locked');
  }

  Future<void> _change(BuildContext context, WidgetRef ref) async {
    final current = await askForPin(context, title: 'Change website PIN', label: 'Current PIN');
    if (current == null || !context.mounted) return;
    final next = await askForPin(context, title: 'Change website PIN', label: 'New PIN', confirm: true, message: pinRule);
    if (next == null || !context.mounted) return;
    await runAction(
      context,
      () => ref.read(lockProvider.notifier).changePin(current, next),
      success: 'PIN changed. Other devices have to unlock again.',
    );
  }

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final pin = await askForPin(
      context,
      title: 'Turn off website PIN',
      message: 'Anyone who can open the website on this computer can then use it, and network access is turned off.',
    );
    if (pin == null || !context.mounted) return;
    await runAction(context, () async {
      await ref.read(lockProvider.notifier).removePin(pin);
      ref.invalidate(serverSettingsProvider);
    }, success: 'Website PIN lock is off');
  }

  Future<void> _network(BuildContext context, WidgetRef ref, bool on) => runAction(context, () async {
        await ref.read(apiProvider).updateSettings({'network_access': on});
        ref.invalidate(serverSettingsProvider);
        ref.invalidate(lockProvider);
      }, success: on ? 'Restart Resonance to open it to your network' : 'Restart Resonance to close it to your network');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(lockProvider).value;
    final settings = ref.watch(serverSettingsProvider).value;
    if (status == null) return const SizedBox.shrink();
    final address = status.lanAddresses.isEmpty ? null : 'http://${status.lanAddresses.first}:8090';
    final networkOn = settings?.networkAccess ?? false;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SectionHeader(title: 'Security'),
      if (!status.pinSet)
        ListTile(
          leading: const Icon(Icons.lock_outline),
          title: const Text('Set up website PIN lock'),
          subtitle: Text(status.canSetUp
              ? 'Ask for a PIN before the website can be used. The desktop app never asks.'
              : 'Can only be set up on the computer running Resonance'),
          enabled: status.canSetUp,
          onTap: () => _setUp(context, ref),
        )
      else ...[
        if (status.desktopApp)
          const ListTile(
            leading: Icon(Icons.lock),
            title: Text('Website PIN lock is on'),
            subtitle: Text('Browsers must enter the PIN. This desktop app is never locked.'),
          )
        else
          ListTile(
            leading: const Icon(Icons.lock),
            title: const Text('Lock now'),
            subtitle: const Text('Website PIN lock is on. Also locks itself after 12 hours unused.'),
            onTap: () => runAction(context, () => ref.read(lockProvider.notifier).lock()),
          ),
        ListTile(
          leading: const Icon(Icons.password),
          title: const Text('Change website PIN'),
          onTap: () => _change(context, ref),
        ),
        if (status.isLocal)
          ListTile(
            leading: const Icon(Icons.lock_open),
            title: const Text('Turn off website PIN lock'),
            onTap: () => _remove(context, ref),
          ),
      ],
      SwitchListTile(
        secondary: const Icon(Icons.wifi),
        value: networkOn,
        title: const Text('Open on my home network'),
        subtitle: Text(!status.pinSet
            ? 'Set up a website PIN first. Other devices could use Resonance without one.'
            : networkOn
                ? 'Other devices on your Wi-Fi can open ${address ?? 'this computer\'s address'} and unlock '
                    'it with your PIN. Audio is still processed only on this computer. '
                    'Takes effect next time Resonance starts.'
                : 'Let your phone or other computers on your Wi-Fi open the website. Everything still runs on '
                    'this computer.'),
        onChanged: status.pinSet && settings != null && status.isLocal ? (v) => _network(context, ref, v) : null,
      ),
    ]);
  }
}
