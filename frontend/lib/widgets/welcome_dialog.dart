import 'package:material_ui/material_ui.dart';

import '../screens/settings/settings_screen.dart' show disclaimerText;
import '../theme.dart';

const _coral = Color(0xFFFF5C7A);

/// The first thing a new user sees: what Resonance does, the personal-use note, and a
/// way in. Shown once (see DisclaimerNotifier).
Future<void> showWelcome(BuildContext context, {required VoidCallback onAccept}) => showGeneralDialog<void>(
  context: context,
  barrierDismissible: false,
  barrierColor: Colors.black.withValues(alpha: 0.75),
  transitionDuration: const Duration(milliseconds: 420),
  pageBuilder: (dialogContext, _, _) => _WelcomeCard(
    onAccept: () {
      onAccept();
      Navigator.of(dialogContext).pop();
    },
  ),
  transitionBuilder: (_, animation, _, child) {
    final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
    return FadeTransition(
      opacity: curved,
      child: ScaleTransition(scale: Tween(begin: 0.94, end: 1.0).animate(curved), child: child),
    );
  },
);

class _WelcomeCard extends StatelessWidget {
  const _WelcomeCard({required this.onAccept});

  final VoidCallback onAccept;

  static const _features = [
    (Icons.travel_explore, 'Search everything', 'YouTube, SoundCloud, Deezer and podcasts in one place'),
    (Icons.auto_awesome, 'Made for you', 'Daily mixes, song radio and picks that learn what you love'),
    (Icons.lyrics_outlined, 'Sing along', 'Synced lyrics that follow the song'),
    (Icons.download_for_offline_outlined, 'Keep it offline', 'Download songs and episodes as MP3s'),
  ];

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Material(
            type: MaterialType.transparency,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                // A violet glow behind the logo. Pre-rendered: some GPUs (and software
                // rendering) draw live gradients as hard bands.
                color: const Color(0xFF141019),
                image: const DecorationImage(
                  image: AssetImage('assets/welcome_bg.jpg'),
                  fit: BoxFit.cover,
                  alignment: Alignment.topCenter,
                ),
                boxShadow: [
                  BoxShadow(color: AppColors.accentDeep.withValues(alpha: 0.35), blurRadius: 60, spreadRadius: -10),
                ],
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(28, 32, 28, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const _Logo(),
                    const SizedBox(height: 20),
                    Text(
                      'Welcome to Resonance',
                      textAlign: TextAlign.center,
                      style: text.headlineMedium?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.5),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'All your music and podcasts, beautifully in one place.',
                      textAlign: TextAlign.center,
                      style: text.bodyLarge?.copyWith(color: AppColors.subtle),
                    ),
                    const SizedBox(height: 24),
                    LayoutBuilder(
                      builder: (context, box) {
                        // Two columns when there's room, so the card stays short.
                        final columns = box.maxWidth >= 420 ? 2 : 1;
                        const gap = 16.0;
                        final width = (box.maxWidth - gap * (columns - 1)) / columns;
                        return Wrap(
                          spacing: gap,
                          children: [
                            for (final (i, f) in _features.indexed)
                              SizedBox(
                                width: width,
                                child: _Feature(icon: f.$1, title: f.$2, body: f.$3, delay: i),
                              ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.info_outline, size: 18, color: AppColors.subtle),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(disclaimerText, style: text.bodySmall?.copyWith(color: AppColors.subtle)),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: FilledButton(
                        autofocus: true,
                        onPressed: onAccept,
                        style: FilledButton.styleFrom(
                          shape: const StadiumBorder(),
                          textStyle: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        child: const Text('Get started'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Logo extends StatelessWidget {
  const _Logo();

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: const Duration(milliseconds: 900),
    curve: Curves.easeOutBack,
    builder: (_, t, child) => Transform.scale(scale: 0.7 + 0.3 * t, child: child),
    child: Container(
      width: 96,
      height: 96,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(color: AppColors.accent.withValues(alpha: 0.45), blurRadius: 32, spreadRadius: 2),
          BoxShadow(color: _coral.withValues(alpha: 0.18), blurRadius: 48, offset: const Offset(0, 12)),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: Image.asset('assets/logo.png', fit: BoxFit.cover),
      ),
    ),
  );
}

class _Feature extends StatelessWidget {
  const _Feature({required this.icon, required this.title, required this.body, required this.delay});

  final IconData icon;
  final String title;
  final String body;
  final int delay;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    // Each line slides in a moment after the previous one.
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 500 + 120 * delay),
      curve: Interval(0.25 * delay / 4 + 0.2, 1, curve: Curves.easeOutCubic),
      builder: (_, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, 12 * (1 - t)), child: child),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                gradient: LinearGradient(
                  colors: [AppColors.accentDeep.withValues(alpha: 0.9), _coral.withValues(alpha: 0.75)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
              child: Icon(icon, color: Colors.white, size: 22),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(body, style: text.bodySmall?.copyWith(color: AppColors.subtle)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
