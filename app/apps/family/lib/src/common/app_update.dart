import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:domain/domain.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../api/server_address.dart';
import '../data/store_providers.dart';
import 'l10n.dart';

/// Whether a newer build is out (docs/releasing.md): the family's server
/// announces the latest release at `/app/latest.json`, this install knows
/// its own build from the notes bundled with it, and the platform says
/// where it was installed from, which is where the newer one comes from.

/// This build's number, from the notes bundled with it (tool/whats_new.py;
/// a test keeps it equal to the pubspec's).
final currentBuildProvider = FutureProvider<int>((ref) async {
  final data = jsonDecode(
    await rootBundle.loadString('assets/whats_new.json'),
  ) as Map<String, dynamic>;
  return data['build'] as int;
});

final installSourceProvider = FutureProvider<InstallSource>((ref) async {
  try {
    return InstallSource.fromName(
      await const MethodChannel('family/install')
          .invokeMethod<String>('source'),
    );
  } on Object {
    return InstallSource.unknown;
  }
});

/// What the server announces; null when it can't be reached or announces
/// nothing. Asked afresh whenever this is read again (invalidated by
/// "Check for updates").
final latestReleaseProvider = FutureProvider<LatestRelease?>((ref) async {
  final server = ref.watch(serverProvider);
  try {
    final response = await http
        .get(server.resolve('/app/latest.json'))
        .timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) return null;
    return LatestRelease.parse(jsonDecode(utf8.decode(response.bodyBytes)));
  } on Object catch (e) {
    debugPrint('No release announcement: $e');
    return null;
  }
});

final updateOfferProvider = FutureProvider<UpdateOffer?>((ref) async {
  final latest = await ref.watch(latestReleaseProvider.future);
  if (latest == null) return null;
  return UpdateOffer.from(
    currentBuild: await ref.watch(currentBuildProvider.future),
    latest: latest,
    source: await ref.watch(installSourceProvider.future),
  );
});

/// Opens wherever the newer build is. False when nothing could be opened,
/// or there is nothing to open (a phone installed from the computer).
Future<bool> openUpdate(UpdateRoute route) async {
  const androidId = 'io.github.johancarlstedt.family';
  const appStoreId = '6814129348';
  final tries = switch (route) {
    UpdateRoute.playStore => [
      Uri.parse('market://details?id=$androidId'),
      Uri.parse('https://play.google.com/store/apps/details?id=$androidId'),
    ],
    UpdateRoute.appStore => [
      Uri.parse('itms-apps://apps.apple.com/app/id$appStoreId'),
    ],
    UpdateRoute.testFlight => [
      Uri.parse('itms-beta://'),
      Uri.parse('https://testflight.apple.com/'),
    ],
    UpdateRoute.fromComputer => const <Uri>[],
  };
  for (final uri in tries) {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        return true;
      }
    } on Object {
      // The next one, then.
    }
  }
  return false;
}

/// The button for an offer, or, for a phone installed from the computer,
/// the sentence saying who to ask.
class UpdateAction extends StatelessWidget {
  const UpdateAction({super.key, required this.offer, this.onOpened});

  final UpdateOffer offer;
  final VoidCallback? onOpened;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final label = switch (offer.route) {
      UpdateRoute.playStore => l10n.updateInPlay,
      UpdateRoute.appStore => l10n.updateInAppStore,
      UpdateRoute.testFlight => l10n.updateInTestFlight,
      UpdateRoute.fromComputer => null,
    };
    if (label == null) {
      return Text(
        l10n.updateFromComputer,
        style: Theme.of(context).textTheme.bodyMedium,
      );
    }
    return FilledButton.icon(
      icon: const Icon(Icons.system_update),
      label: Text(label),
      onPressed: () async {
        await openUpdate(offer.route);
        onOpened?.call();
      },
    );
  }
}

/// What a newer build brings, as the announcement gives it.
class UpdateNotes extends StatelessWidget {
  const UpdateNotes({super.key, required this.offer});

  final UpdateOffer offer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final notes = offer.notes(Localizations.localeOf(context).languageCode);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (build, text) in notes) ...[
          if (notes.length > 1)
            Text(
              context.l10n.whatsNewBuild(build),
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          Text(text, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 8),
        ],
      ],
    );
  }
}

/// Says so when the app opens and a newer build is out: a build not
/// mentioned before at once, the same one again a day later. About shows
/// it always.
class UpdateNotice extends ConsumerStatefulWidget {
  const UpdateNotice({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<UpdateNotice> createState() => _UpdateNoticeState();
}

class _UpdateNoticeState extends ConsumerState<UpdateNotice> {
  static const _buildKey = 'update.announcedBuild';
  static const _atKey = 'update.announcedAt';

  Timer? _wait;

  @override
  void initState() {
    super.initState();
    // Widget tests pump the whole shell and would find the sheet over
    // every screen they look at.
    if (!kIsWeb && Platform.environment.containsKey('FLUTTER_TEST')) return;
    // After "What's new", which an update that has just landed shows
    // first; this is about the one after it.
    _wait = Timer(const Duration(seconds: 3), _check);
  }

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    try {
      final offer = await ref.read(updateOfferProvider.future);
      if (offer == null || !mounted) return;
      final prefs = await ref.read(devicePreferencesProvider.future);
      final now = DateTime.now().toUtc();
      if (!UpdateOffer.shouldAnnounce(
        build: offer.latest.build,
        lastBuild: int.tryParse(await prefs.read(_buildKey) ?? ''),
        lastAt: DateTime.tryParse(await prefs.read(_atKey) ?? ''),
        now: now,
      )) {
        return;
      }
      await prefs.write(_buildKey, '${offer.latest.build}');
      await prefs.write(_atKey, now.toIso8601String());
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => _UpdateSheet(offer: offer),
      );
    } on Object catch (e) {
      // Never in the way: without it the app is just the app.
      debugPrint('Update offer not shown: $e');
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _UpdateSheet extends StatelessWidget {
  const _UpdateSheet({required this.offer});

  final UpdateOffer offer;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.updateAvailable(offer.latest.version, offer.latest.build),
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 16),
              UpdateNotes(offer: offer),
              const SizedBox(height: 16),
              UpdateAction(
                offer: offer,
                onOpened: () => Navigator.pop(context),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(l10n.updateLater),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
