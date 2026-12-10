/// Web build: the backend is run separately, so there is nothing to launch.
class BackendLauncher {
  static Future<BackendLauncher?> ensureRunning({required String baseUrl}) async => null;

  void stop() {}

  /// A web page can't read the desktop app key; the website always uses the PIN lock.
  static String localAppKey({required String baseUrl}) => '';
}
