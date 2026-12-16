import '../services/credential_store.dart';

/// API keys for the gap-filling sources, kept in [CredentialStore] like every
/// other secret.
class ExtraScraperKeysRepository {
  ExtraScraperKeysRepository._();

  static const String theGamesDb = 'thegamesdb_api_key';
  static const String steamGridDb = 'steamgriddb_api_key';

  static Future<String> read(String name) async {
    try {
      return await CredentialStore.read(name) ?? '';
    } on CredentialStoreException {
      return '';
    }
  }

  static Future<void> write(String name, String value) =>
      value.trim().isEmpty
      ? CredentialStore.delete(name)
      : CredentialStore.write(name, value.trim());
}
