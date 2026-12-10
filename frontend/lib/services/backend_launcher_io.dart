import 'dart:async';
import 'dart:io';

/// Desktop builds ship the backend next to the app (see packaging/). If nothing is
/// answering on the configured local address, start the bundled copy and stop it again
/// when the app exits. Development runs (no bundled backend) are left alone.
class BackendLauncher {
  BackendLauncher._(this._process);

  final Process _process;

  static Future<BackendLauncher?> ensureRunning({required String baseUrl}) async {
    if (!(Platform.isMacOS || Platform.isWindows || Platform.isLinux)) return null;
    final uri = Uri.tryParse(baseUrl);
    if (uri == null || !const {'127.0.0.1', 'localhost'}.contains(uri.host)) return null;
    final binary = _bundledBackend();
    if (binary == null || await _healthy(uri)) return null;

    final process = await Process.start(
      binary.path,
      const [],
      // The backend exits on its own if this app dies without a clean shutdown.
      environment: {'RESONANCE_PORT': '${uri.port}', 'RESONANCE_PARENT_PID': '$pid'},
      workingDirectory: binary.parent.path,
    );
    // Undrained pipes fill up and would block the backend once it logs enough.
    process.stdout.listen((_) {});
    process.stderr.listen((_) {});
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (DateTime.now().isBefore(deadline) && !await _healthy(uri)) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return BackendLauncher._(process);
  }

  void stop() => _process.kill();

  /// The key that marks this desktop app as trusted, so the website's PIN lock doesn't
  /// apply to it. Written by the backend into its data folder (same rules as config.py);
  /// a web page can never read it. Empty when the backend isn't on this computer.
  static String localAppKey({required String baseUrl}) {
    if (!(Platform.isMacOS || Platform.isWindows || Platform.isLinux)) return '';
    final uri = Uri.tryParse(baseUrl);
    if (uri == null || !const {'127.0.0.1', 'localhost', '::1'}.contains(uri.host)) return '';
    final env = Platform.environment;
    final String root;
    if ((env['RESONANCE_HOME'] ?? '').isNotEmpty) {
      root = env['RESONANCE_HOME']!.replaceFirst(RegExp(r'^~'), env['HOME'] ?? '');
    } else if (Platform.isWindows && (env['APPDATA'] ?? '').isNotEmpty) {
      root = '${env['APPDATA']}\\.resonance';
    } else {
      root = '${env['HOME'] ?? env['USERPROFILE'] ?? ''}/.resonance';
    }
    try {
      return File('$root${Platform.pathSeparator}app.key').readAsStringSync().trim();
    } on FileSystemException {
      return '';
    }
  }

  static File? _bundledBackend() {
    final exeDir = File(Platform.resolvedExecutable).parent;
    final candidates = <String>[
      if (Platform.isMacOS) '${exeDir.parent.path}/Resources/backend/resonance-backend',
      if (Platform.isWindows) '${exeDir.path}\\backend\\resonance-backend.exe',
      if (Platform.isLinux) '${exeDir.parent.path}/backend/resonance-backend',
    ];
    for (final path in candidates) {
      final file = File(path);
      if (file.existsSync()) return file;
    }
    return null;
  }

  static Future<bool> _healthy(Uri base) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 1);
    try {
      final request = await client.getUrl(base.replace(path: '/health'));
      final response = await request.close().timeout(const Duration(seconds: 2));
      await response.drain<void>();
      return response.statusCode == 200;
    } on Object {
      return false;
    } finally {
      client.close(force: true);
    }
  }
}
