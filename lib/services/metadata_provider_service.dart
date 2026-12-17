import '../repositories/scraper_repository.dart';
import 'logger_service.dart';
import 'multi_provider_api_keys_service.dart';
import 'neoassets_scraper/neoassets_scrape_service.dart';
import 'screenscraper_service.dart';
import 'unified_scraper_service.dart';

/// The metadata providers a user can scrape with. Only one session provider
/// is signed in at a time: signing in to one signs the other out, while
/// TheGamesDB and SteamGridDB can be configured with API keys and combined
/// alongside ScreenScraper.
enum MetadataProviderKind { neoAssets, screenScraper, theGamesDb, steamGridDb }

/// Routes "scrape this game" and the signed-in checks to the active provider
/// or the combined multi-provider pipeline.
class MetadataProviderService {
  MetadataProviderService._();

  static Future<MetadataProviderKind?> active() async {
    if (await NeoAssetsScrapeService.isSignedIn()) {
      return MetadataProviderKind.neoAssets;
    }
    if (await ScreenScraperService.hasSavedCredentials()) {
      return MetadataProviderKind.screenScraper;
    }
    if (await MultiProviderApiKeysService.hasTheGamesDbKey()) {
      return MetadataProviderKind.theGamesDb;
    }
    if (await MultiProviderApiKeysService.hasSteamGridDbKey()) {
      return MetadataProviderKind.steamGridDb;
    }
    return null;
  }

  static Future<bool> hasActiveSession() async =>
      (await active()) != null ||
      await UnifiedScraperService.hasAnyAuthenticatedProvider();

  static Future<bool> supportsIdentify() async =>
      (await active()) == MetadataProviderKind.screenScraper;

  static Future<Map<String, dynamic>> scrapeSingleGame({
    required String appSystemId,
    required String romName,
    required String systemFolder,
    required String romPath,
    String? gameName,
    Function(String status, double progress)? onProgress,
    bool forceOverwrite = false,
  }) async {
    if (await active() == MetadataProviderKind.neoAssets) {
      return NeoAssetsScrapeService.scrapeSingleGame(
        appSystemId: appSystemId,
        romName: romName,
        systemFolder: systemFolder,
        romPath: romPath,
        gameName: gameName,
        onProgress: onProgress,
        forceOverwrite: forceOverwrite,
      );
    }
    return UnifiedScraperService.scrapeSingleGame(
      appSystemId: appSystemId,
      romName: romName,
      systemFolder: systemFolder,
      romPath: romPath,
      gameName: gameName,
      onProgress: onProgress,
      forceOverwrite: forceOverwrite,
    );
  }

  static Future<int> syncTitlesToLanguage(String language) async {
    try {
      return await ScraperRepository.applyRegionalNames(language);
    } catch (e) {
      LoggerService.instance.w('Could not retitle games for $language: $e');
      return 0;
    }
  }

  static Future<void> signOut(MetadataProviderKind kind) async {
    switch (kind) {
      case MetadataProviderKind.neoAssets:
        await NeoAssetsScrapeService.signOut();
      case MetadataProviderKind.screenScraper:
        await ScreenScraperService.clearCredentials();
      case MetadataProviderKind.theGamesDb:
        await MultiProviderApiKeysService.setTheGamesDbApiKey('');
      case MetadataProviderKind.steamGridDb:
        await MultiProviderApiKeysService.setSteamGridDbApiKey('');
    }
  }
}
