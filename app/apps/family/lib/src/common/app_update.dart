import 'dart:async';
import 'dart:convert';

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

/// Whether a newer build is out (docs/releasing.md), the way the Smart
/// Trainer app does it: the server answers `GET /v1/app/version` with the
/// latest and minimum build per platform, which the release scripts set
/// right after an upload; this install compares its own build, a card on
/// Today says so (dismissable until the next build, or not at all below
/// the minimum), and About has the same with "Check for a new version".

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

final updateStateProvider =
    AsyncNotifierProvider<UpdateController, UpdateState>(UpdateController.new);

class UpdateController extends AsyncNotifier<UpdateState> {
  static const _answerKey = 'appVersion.answer.v1';
  static const _dismissedKey = 'appVersion.dismissed';

  String get _platform =>
      defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android';

  /// From the cache: this runs at start-up, and the last answer is good
  /// enough to show until the sync cycle asks again.
  @override
  Future<UpdateState> build() async {
    final prefs = await ref.watch(devicePreferencesProvider.future);
    final build = await ref.watch(currentBuildProvider.future);
    final raw = await prefs.read(_answerKey);
    Object? answer;
    try {
      answer = raw == null ? null : jsonDecode(raw);
    } on FormatException {
      answer = null;
    }
    return updateState(
      build,
      AppRelease.forPlatform(answer, _platform),
      dismissed: int.tryParse(await prefs.read(_dismissedKey) ?? ''),
    );
  }

  /// Asks the server. Offline, or a server without the endpoint, keeps the
  /// cache. True when the server answered.
  Future<bool> refresh() async {
    final server = ref.read(serverProvider);
    try {
      final response = await http
          .get(server.resolve('/v1/app/version'))
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return false;
      final answer = jsonDecode(utf8.decode(response.bodyBytes));
      if (answer is! Map) return false;
      final prefs = await ref.read(devicePreferencesProvider.future);
      await prefs.write(_answerKey, jsonEncode(answer));
      ref.invalidateSelf();
      await future;
      return true;
    } on Object catch (e) {
      debugPrint('App version not checked: $e');
      return false;
    }
  }

  /// Hides the card on Today until a newer build than [build] comes.
  Future<void> dismiss(int build) async {
    final prefs = await ref.read(devicePreferencesProvider.future);
    await prefs.write(_dismissedKey, '$build');
    ref.invalidateSelf();
  }

  /// What About shows: the same, but a dismissed card still counts.
  Future<UpdateState> undismissed() async {
    final prefs = await ref.read(devicePreferencesProvider.future);
    final raw = await prefs.read(_answerKey);
    Object? answer;
    try {
      answer = raw == null ? null : jsonDecode(raw);
    } on FormatException {
      answer = null;
    }
    return updateState(
      await ref.read(currentBuildProvider.future),
      AppRelease.forPlatform(answer, _platform),
    );
  }
}

/// Opens TestFlight or Google Play at the app; the https link when the
/// first can't be opened (TestFlight not installed).
Future<bool> openUpdate(AppRelease release) async {
  for (final url in [release.url, release.fallbackUrl]) {
    final uri = url == null ? null : Uri.tryParse(url);
    if (uri == null) continue;
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        return true;
      }
    } on Object {
      continue;
    }
  }
  return false;
}

/// A new version on Today: a discreet card that can be dismissed until the
/// next build, or a clear warning when this build is below the minimum.
/// A phone installed from the computer gets a sentence instead of a
/// button: no store has its next build.
class UpdateCard extends ConsumerWidget {
  const UpdateCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(updateStateProvider).value ?? UpdateState.none;
    if (state.level == UpdateLevel.none) return const SizedBox.shrink();
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final required = state.level == UpdateLevel.required;
    final release = state.release;
    final local =
        ref.watch(installSourceProvider).value?.updatesFromComputer ?? false;
    return Card(
      key: Key(required ? 'updateRequired' : 'updateCard'),
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      color: required
          ? theme.colorScheme.errorContainer
          : theme.colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
        child: Row(
          children: [
            Icon(required ? Icons.error_outline : Icons.system_update),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    required
                        ? l10n.updateRequiredTitle
                        : l10n.updateAvailable(release.label()),
                    style: theme.textTheme.titleSmall,
                  ),
                  if (local)
                    Text(
                      l10n.updateFromComputer,
                      style: theme.textTheme.bodySmall,
                    ),
                ],
              ),
            ),
            if (!local)
              TextButton(
                key: const Key('updateOpen'),
                onPressed: () => openUpdate(release),
                child: Text(l10n.updateAction),
              ),
            if (!required && release.latestBuild != null)
              IconButton(
                key: const Key('updateDismiss'),
                tooltip: l10n.updateDismiss,
                icon: const Icon(Icons.close),
                onPressed: () => ref
                    .read(updateStateProvider.notifier)
                    .dismiss(release.latestBuild!),
              ),
          ],
        ),
      ),
    );
  }
}

/// The same under About, with "Check for a new version": asks the server
/// now and says whether this is the latest build, or offers the update.
/// Not dismissable here.
class UpdateSection extends ConsumerStatefulWidget {
  const UpdateSection({super.key});

  @override
  ConsumerState<UpdateSection> createState() => _UpdateSectionState();
}

class _UpdateSectionState extends ConsumerState<UpdateSection> {
  bool _checking = false;
  String? _result;
  UpdateState? _state;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final state = await ref.read(updateStateProvider.notifier).undismissed();
    if (mounted) setState(() => _state = state);
  }

  Future<void> _check() async {
    final l10n = context.l10n;
    setState(() {
      _checking = true;
      _result = null;
    });
    final controller = ref.read(updateStateProvider.notifier);
    final answered = await controller.refresh();
    final state = await controller.undismissed();
    if (!mounted) return;
    setState(() {
      _checking = false;
      _state = state;
      _result = state.level != UpdateLevel.none
          ? null
          : answered
          ? l10n.updateCheckLatest
          : l10n.updateCheckUnknown;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final state = _state ?? UpdateState.none;
    final available = state.level != UpdateLevel.none;
    final local =
        ref.watch(installSourceProvider).value?.updatesFromComputer ?? false;
    return Card(
      margin: EdgeInsets.zero,
      color: available ? theme.colorScheme.secondaryContainer : null,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (available) ...[
              Text(
                state.level == UpdateLevel.required
                    ? l10n.updateRequiredTitle
                    : l10n.updateAvailable(state.release.label()),
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              if (local)
                Text(l10n.updateFromComputer)
              else
                FilledButton.icon(
                  key: const Key('aboutUpdateOpen'),
                  icon: const Icon(Icons.system_update),
                  label: Text(l10n.updateAction),
                  onPressed: () => openUpdate(state.release),
                ),
              const SizedBox(height: 8),
            ],
            OutlinedButton.icon(
              key: const Key('checkForUpdate'),
              onPressed: _checking ? null : _check,
              icon: _checking
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh),
              label: Text(l10n.updateCheck),
            ),
            if (_result case final text?) ...[
              const SizedBox(height: 8),
              Text(
                text,
                key: const Key('updateCheckResult'),
                style: theme.textTheme.bodyMedium,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
