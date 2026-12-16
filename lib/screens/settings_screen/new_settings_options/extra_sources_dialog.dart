import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../providers/scraping_provider.dart';
import '../../../repositories/extra_scraper_keys_repository.dart';
import '../../../services/extra_scrapers/extra_scraper_clients.dart';
import '../../../services/extra_scrapers/gap_fill_service.dart';

/// API keys for TheGamesDB and SteamGridDB, and the run button.
class ExtraSourcesDialog extends StatefulWidget {
  const ExtraSourcesDialog({super.key});

  @override
  State<ExtraSourcesDialog> createState() => _ExtraSourcesDialogState();
}

class _ExtraSourcesDialogState extends State<ExtraSourcesDialog> {
  final _tgdb = TextEditingController();
  final _sgdb = TextEditingController();
  String _status = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _tgdb.text = await ExtraScraperKeysRepository.read(
      ExtraScraperKeysRepository.theGamesDb,
    );
    _sgdb.text = await ExtraScraperKeysRepository.read(
      ExtraScraperKeysRepository.steamGridDb,
    );
  }

  @override
  void dispose() {
    _tgdb.dispose();
    _sgdb.dispose();
    super.dispose();
  }

  void _show(String text) {
    if (mounted) setState(() => _status = text);
  }

  Future<void> _save() async {
    await ExtraScraperKeysRepository.write(
      ExtraScraperKeysRepository.theGamesDb,
      _tgdb.text,
    );
    await ExtraScraperKeysRepository.write(
      ExtraScraperKeysRepository.steamGridDb,
      _sgdb.text,
    );
  }

  Future<void> _test(String name, Future<bool> Function() check) async {
    _show('Testing $name...');
    try {
      final ok = await check();
      if (ok) await _save();
      _show(ok ? '$name: key works and is saved.' : '$name: test failed.');
    } catch (e) {
      _show(
        e is ExtraSourceRefused ? '$e' : '$name: could not connect.',
      );
    }
  }

  Future<void> _run() async {
    final scraping = context.read<ScrapingProvider>();
    await _save();
    final result = await GapFillService.run(_show);
    scraping.markArtworkUpdated();
    _show(result);
  }

  Widget _field(
    String name,
    TextEditingController controller,
    Future<bool> Function() check,
  ) => Row(
    children: [
      Expanded(
        child: TextField(
          controller: controller,
          obscureText: true,
          decoration: InputDecoration(labelText: '$name API key'),
        ),
      ),
      TextButton(
        onPressed: () => _test(name, check),
        child: const Text('Test'),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Extra sources'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _field(
            'TheGamesDB',
            _tgdb,
            () => TheGamesDbClient(_tgdb.text.trim()).test(),
          ),
          _field(
            'SteamGridDB',
            _sgdb,
            () => SteamGridDbClient(_sgdb.text.trim()).test(),
          ),
          const SizedBox(height: 12),
          Text(_status),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => GapFillService.cancelled = true,
        child: const Text('Stop'),
      ),
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Close'),
      ),
      FilledButton(onPressed: _run, child: const Text('Fill missing')),
    ],
  );
}
