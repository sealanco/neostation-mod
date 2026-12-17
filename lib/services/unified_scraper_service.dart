import 'package:flutter/material.dart';
import 'package:neostation/l10n/app_locale.dart';
import 'package:neostation/providers/scraping_provider.dart';
import 'package:neostation/repositories/scraper_repository.dart';
import 'package:neostation/services/logger_service.dart';
import 'package:neostation/data/datasources/sqlite_service.dart';
import 'package:neostation/services/multi_provider_api_keys_service.dart';
import 'package:neostation/services/screenscraper_service.dart';
import 'package:neostation/services/steamgriddb/steamgriddb_service.dart';
import 'package:neostation/services/thegamesdb/thegamesdb_service.dart';

/// Coordinates ScreenScraper, TheGamesDB, and SteamGridDB so they complement
/// each other across metadata enrichment and asset downloads (boxart,
/// wallpapers/fanart, details, videos, logos/wheels, screenshots, icons).
class UnifiedScraperService {
  UnifiedScraperService._();

  static final _log = LoggerService.instance;
  static bool _isRunning = false;

  /// Returns true if at least one provider (ScreenScraper credentials,
  /// TheGamesDB API key, or SteamGridDB API key) is authenticated/configured.
  static Future<bool> hasAnyAuthenticatedProvider() async {
    final hasSs = await ScreenScraperService.hasSavedCredentials();
    final hasTgdb = await TheGamesDbService.isConfigured();
    final hasSgdb = await SteamGridDbService.isConfigured();
    return hasSs || hasTgdb || hasSgdb;
  }

  /// Scrapes a single ROM using all enabled & authenticated providers.
  static Future<Map<String, dynamic>> scrapeSingleGame({
    required String appSystemId,
    required String romName,
    required String systemFolder,
    required String romPath,
    String? gameName,
    Function(String status, double progress)? onProgress,
    bool forceOverwrite = false,
  }) async {
    if (!await hasAnyAuthenticatedProvider()) {
      return {'success': false, 'message': AppLocale.scrapeNoCredentials};
    }

    final cfg = await MultiProviderApiKeysService.loadConfig();
    final useSs =
        (cfg['enable_screenscraper'] as bool? ?? true) &&
        await ScreenScraperService.hasSavedCredentials();
    final useTgdb =
        (cfg['enable_thegamesdb'] as bool? ?? true) &&
        await TheGamesDbService.isConfigured();
    final useSgdb =
        (cfg['enable_steamgriddb'] as bool? ?? true) &&
        await SteamGridDbService.isConfigured();

    bool isNetworkError(Object e) {
      final msg = e.toString().toLowerCase();
      return msg.contains('socketexception') ||
          msg.contains('failed host lookup') ||
          msg.contains('network is unreachable') ||
          msg.contains('no address associated with hostname') ||
          msg.contains('connection refused') ||
          msg.contains('connection timed out') ||
          msg.contains('clientexception');
    }

    bool anySuccess = false;
    bool hadNetworkError = false;
    String lastMessage = AppLocale.scrapeGameNotFound;

    if (useSs) {
      onProgress?.call('ScreenScraper...', 0.25);
      final ssRes = await ScreenScraperService.scrapeSingleGame(
        appSystemId: appSystemId,
        romName: romName,
        systemFolder: systemFolder,
        romPath: romPath,
        gameName: gameName,
        forceOverwrite: forceOverwrite,
      );
      if (ssRes['success'] == true) {
        anySuccess = true;
        lastMessage = ssRes['message'] ?? AppLocale.scrapeSuccessful;
      }
    }

    final preferredLang = await ScraperRepository.getPreferredLanguage();
    final queryTitle = (gameName != null && gameName.trim().isNotEmpty)
        ? gameName.trim()
        : romName;

    if (useTgdb) {
      onProgress?.call('TheGamesDB...', 0.55);
      try {
        final matches = await TheGamesDbService.searchGames(
          queryTitle,
          systemHint: systemFolder,
        );
        if (matches.isNotEmpty) {
          final top = matches.first;
          final mapped = TheGamesDbService.mapGameToMetadata(
            top,
            romName,
            preferredLanguage: preferredLang,
          );
          if (forceOverwrite) {
            await ScraperRepository.saveGameMetadata(
              mapped,
              appSystemId,
              isFullyScraped: false,
            );
          } else {
            await ScraperRepository.fillGameMetadataGaps(mapped, appSystemId);
          }
          final artCount = await TheGamesDbService.downloadAssetsForGame(
            game: top,
            systemFolder: systemFolder,
            romName: romName,
            appSystemId: appSystemId,
            forceOverwrite: forceOverwrite,
          );
          if (artCount > 0 || mapped['real_name'] != null) {
            anySuccess = true;
            lastMessage = AppLocale.scrapeSuccessful;
          }
        } else {
          _log.d('TheGamesDB: no match for "$queryTitle" ($romName)');
          if (!anySuccess) {
            lastMessage = AppLocale.scrapeGameNotFound;
          }
        }
      } catch (e) {
        if (isNetworkError(e)) hadNetworkError = true;
        _log.w('TheGamesDB step failed for $romName: $e');
      }
    }

    if (useSgdb) {
      onProgress?.call('SteamGridDB...', 0.85);
      try {
        final sgdbMatches = await SteamGridDbService.searchGames(queryTitle);
        if (sgdbMatches.isNotEmpty) {
          final gameId = int.tryParse(
            sgdbMatches.first['id']?.toString() ?? '',
          );
          if (gameId != null) {
            final artCount = await SteamGridDbService.downloadAssetsForGameId(
              gameId: gameId,
              systemFolder: systemFolder,
              romName: romName,
              appSystemId: appSystemId,
              forceOverwrite: forceOverwrite,
            );
            if (artCount > 0) {
              anySuccess = true;
              lastMessage = AppLocale.scrapeSuccessful;
            }
          }
        } else {
          _log.d('SteamGridDB: no match for "$queryTitle" ($romName)');
          if (!anySuccess) {
            lastMessage = AppLocale.scrapeGameNotFound;
          }
        }
      } catch (e) {
        if (isNetworkError(e)) hadNetworkError = true;
        _log.w('SteamGridDB step failed for $romName: $e');
      }
    }

    if (anySuccess) {
      lastMessage = AppLocale.scrapeSuccessful;
      await ScraperRepository.markGameFullyScraped(appSystemId, romName);
      onProgress?.call(lastMessage, 1.0);
      return {'success': true, 'message': lastMessage};
    }

    if (!anySuccess &&
        hadNetworkError &&
        lastMessage == AppLocale.scrapeGameNotFound) {
      return {'success': false, 'message': AppLocale.scrapeUnexpectedError};
    }

    if (!anySuccess &&
        hadNetworkError &&
        lastMessage == AppLocale.scrapeGameNotFound) {
      return {'success': false, 'message': AppLocale.scrapeUnexpectedError};
    }

    return {'success': false, 'message': lastMessage};
  }

  /// Scrapes ROMs across mapped systems using the combined multi-provider
  /// pipeline while updating [ScrapingProvider].
  static Future<bool> scrapeAllRoms(
    BuildContext context,
    ScrapingProvider scrapingProvider, {
    bool Function()? shouldCancel,
  }) async {
    if (_isRunning) {
      _log.w('Multi-provider scrapeAllRoms ignored: already running.');
      return false;
    }
    if (!await hasAnyAuthenticatedProvider()) {
      _log.w(
        'Multi-provider scrapeAllRoms aborted: no authenticated provider configured.',
      );
      return false;
    }

    _isRunning = true;
    try {
      final scraperConfig = await ScraperRepository.getScraperConfig();
      final scrapeMode = scraperConfig['scrape_mode']?.toString() ?? 'new_only';
      final forceOverwrite = scrapeMode == 'all';
      var systemMappings = await ScraperRepository.getSystemMappings();
      if (systemMappings.isEmpty) {
        final db = await SqliteService.getDatabase();
        systemMappings = await db.rawQuery('''
          SELECT
            id as app_system_id,
            screenscraper_id as screenscraper_system_id,
            folder_name as folder_name,
            folder_name as primary_folder_name,
            screenscraper_id as screenscraper_id,
            real_name as real_name
          FROM app_systems
          WHERE folder_name IS NOT NULL
            AND folder_name != ''
        ''');
      }

      final queue = <Map<String, dynamic>>[];
      for (final mapping in systemMappings) {
        final appSystemId = mapping['app_system_id'].toString();
        final roms = await ScraperRepository.getRomsForScraping(
          appSystemId,
          scrapeMode,
        );
        for (final rom in roms) {
          queue.add({
            'appSystemId': appSystemId,
            'systemFolder':
                mapping['primary_folder_name']?.toString() ?? appSystemId,
            'systemName': mapping['real_name']?.toString() ?? appSystemId,
            'filename': rom['filename'].toString(),
            'romPath': rom['rom_path'].toString(),
            'titleName': rom['title_name']?.toString(),
          });
        }
      }

      _log.i(
        'Multi-provider scrapeAllRoms queue built: mode=$scrapeMode, '
        'systems=${systemMappings.length}, queue=${queue.length}',
      );

      if (queue.isEmpty) {
        _log.w('Multi-provider scrapeAllRoms aborted: no ROMs in queue.');
        return false;
      }

      if (!scrapingProvider.isScraping) {
        scrapingProvider.startScraping(maxThreads: 1);
      }

      scrapingProvider.updateProgress(
        totalGames: queue.length,
        processedGames: 0,
        successfulGames: 0,
        failedGames: 0,
      );

      int processed = 0;
      int succeeded = 0;
      int failed = 0;

      for (final item in queue) {
        if (shouldCancel != null && shouldCancel()) {
          scrapingProvider.stopScraping();
          return false;
        }

        scrapingProvider.updateThreadProgress(
          threadId: 1,
          gameName: item['filename'] as String,
          systemName: item['systemName'] as String,
          isActive: true,
          status: ThreadStatus.active,
          currentStep: ThreadProcessingStep.fetchingMetadata,
          progress: 0.1,
        );

        final itemIndex = queue.indexOf(item) + 1;
        final totalItems = queue.length;
        final romFilename = item['filename'] as String;
        final sysLabel = item['systemName'] as String;
        _log.i(
          'Multi-provider scrapeAllRoms [$itemIndex/$totalItems] starting: '
          'system=$sysLabel, rom=$romFilename',
        );

        final res = await scrapeSingleGame(
          appSystemId: item['appSystemId'] as String,
          romName: romFilename,
          systemFolder: item['systemFolder'] as String,
          romPath: item['romPath'] as String,
          gameName: item['titleName'] as String?,
          forceOverwrite: forceOverwrite,
          onProgress: (status, p) {
            final verboseStatus = '[$itemIndex/$totalItems] $status';
            scrapingProvider.updateThreadProgress(
              threadId: 1,
              gameName: romFilename,
              systemName: sysLabel,
              isActive: true,
              status: ThreadStatus.active,
              currentStep: p < 0.5
                  ? ThreadProcessingStep.fetchingMetadata
                  : ThreadProcessingStep.downloadingImages,
              progress: p,
            );
            if (p == 0.25 || p == 0.55 || p == 0.85 || p == 1.0) {
              _log.d(
                'Multi-provider scrapeAllRoms [$itemIndex/$totalItems] $romFilename -> $verboseStatus (${(p * 100).round()}%)',
              );
            }
          },
        );

        processed++;
        if (res['success'] == true) {
          succeeded++;
        } else {
          failed++;
          _log.w(
            'Multi-provider scrapeAllRoms item failed: system=${item['appSystemId']}, '
            'rom=${item['filename']}, message=${res['message']}',
          );
        }

        scrapingProvider.markThreadCompleted(1);
        scrapingProvider.updateProgress(
          totalGames: queue.length,
          processedGames: processed,
          successfulGames: succeeded,
          failedGames: failed,
        );
      }

      scrapingProvider.stopScraping();
      return true;
    } catch (e) {
      _log.e('Multi-provider scrapeAllRoms error: $e');
      scrapingProvider.stopScraping();
      return false;
    } finally {
      _isRunning = false;
    }
  }
}
