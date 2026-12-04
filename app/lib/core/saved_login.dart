import 'session_vault.dart';

/// Account and password kept for the login form. Stored in the same secure
/// store as the session, and never written into logs.
class SavedLogin {
  SavedLogin(this.store);
  final SecretStore store;
  static const accountKey = 'linkx_saved_account';
  static const passwordKey = 'linkx_saved_password';

  Future<({String account, String password})?> read() async {
    final account = (await store.read(accountKey) ?? '').trim();
    final password = await store.read(passwordKey) ?? '';
    if (account.isEmpty || password.isEmpty) return null;
    return (account: account, password: password);
  }

  Future<void> write(String account, String password) async {
    final name = account.trim();
    if (name.isEmpty || password.isEmpty) {
      await clear();
      return;
    }
    await store.write(accountKey, name);
    await store.write(passwordKey, password);
  }

  Future<void> clear() async {
    await store.delete(accountKey);
    await store.delete(passwordKey);
  }
}
