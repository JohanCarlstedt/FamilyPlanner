/// Where this install came from, which decides where a newer one comes
/// from: a store opens, TestFlight opens, or someone plugs the phone in.
enum InstallSource {
  play,
  appStore,
  testFlight,

  /// Installed from the Mac: a child's phone, or a development build.
  local,
  unknown;

  /// As the platform channel names it.
  static InstallSource fromName(String? name) => switch (name) {
        'play' => play,
        'appstore' => appStore,
        'testflight' => testFlight,
        'local' => local,
        _ => unknown,
      };
}

enum UpdateRoute { playStore, appStore, testFlight, fromComputer }

/// The release the family's server announces (`/app/latest.json`, written
/// by tool/whats_new.py): its build number, version and the notes of the
/// last few builds. Metadata about the app, never the family's content.
class LatestRelease {
  const LatestRelease({
    required this.build,
    required this.version,
    this.notes = const {},
  });

  final int build;
  final String version;

  /// Per build, per language (`en-GB`, `sv`).
  final Map<int, Map<String, String>> notes;

  /// Null for anything that isn't an announcement: a server without the
  /// file answers with whatever it answers, and that is no reason to
  /// trouble anyone.
  static LatestRelease? parse(Object? json) {
    if (json
        case {
          'build': final int build,
          'version': final String version,
        }) {
      final raw = (json as Map)['notes'];
      return LatestRelease(
        build: build,
        version: version,
        notes: {
          if (raw is Map)
            for (final MapEntry(:key, :value) in raw.entries)
              if (int.tryParse('$key') case final b? when value is Map)
                b: {
                  for (final MapEntry(key: lang, value: text) in value.entries)
                    if (text is String) '$lang': text,
                },
        },
      );
    }
    return null;
  }
}

/// A newer release than this install, and the way to it.
class UpdateOffer {
  const UpdateOffer._(this.currentBuild, this.latest, this.route);

  final int currentBuild;
  final LatestRelease latest;
  final UpdateRoute route;

  /// Null when this install is the latest, or ahead of it (a build not yet
  /// announced), or nothing is announced.
  static UpdateOffer? from({
    required int currentBuild,
    required LatestRelease? latest,
    required InstallSource source,
  }) {
    if (latest == null || latest.build <= currentBuild) return null;
    return UpdateOffer._(
        currentBuild,
        latest,
        switch (source) {
          InstallSource.play => UpdateRoute.playStore,
          InstallSource.appStore => UpdateRoute.appStore,
          InstallSource.testFlight => UpdateRoute.testFlight,
          InstallSource.local ||
          InstallSource.unknown =>
            UpdateRoute.fromComputer,
        });
  }

  /// What every build since this one brought, newest first, in
  /// [language] (`sv`, else British English).
  List<(int, String)> notes(String language) => [
        for (final MapEntry(key: build, value: text) in latest.notes.entries)
          if (build > currentBuild && build <= latest.build)
            if (text[language == 'sv' ? 'sv' : 'en-GB'] ?? text['en-GB']
                case final line?)
              (build, line),
      ]..sort((a, b) => b.$1.compareTo(a.$1));

  /// Whether opening the app should say so: a build not mentioned before
  /// at once, the same one again only after a day, so it is seen without
  /// being in the way every time the phone is picked up.
  static bool shouldAnnounce({
    required int build,
    required int? lastBuild,
    required DateTime? lastAt,
    required DateTime now,
  }) =>
      lastBuild != build ||
      lastAt == null ||
      now.difference(lastAt) >= const Duration(days: 1);
}
