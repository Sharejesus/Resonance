/// Web build: the backend is run separately, so there is nothing to launch.
class BackendLauncher {
  static Future<BackendLauncher?> ensureRunning({required String baseUrl}) async => null;

  void stop() {}
}
