/// Where this install came from (the app's `family/install` channel).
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

  /// No store has this install's next build: someone plugs it in. An
  /// unknown source keeps the store link, which is right far more often.
  bool get updatesFromComputer => this == local;
}

/// The newest build for one platform, as `GET /v1/app/version` gives it
/// (docs/releasing.md). The release scripts set it on the server right
/// after an upload, so a build is announced once it can be installed.
class AppRelease {
  const AppRelease({
    this.latestBuild,
    this.latestVersion,
    this.minBuild,
    this.url,
    this.fallbackUrl,
  });

  final int? latestBuild;
  final String? latestVersion;

  /// Builds below this are no longer supported.
  final int? minBuild;

  /// TestFlight (`itms-beta://…`) or Google Play.
  final String? url;

  /// The https link when [url] can't be opened (TestFlight not installed).
  final String? fallbackUrl;

  /// [platform] (`ios` or `android`) out of the whole answer. Anything
  /// unexpected is no announcement, never an error.
  static AppRelease forPlatform(Object? answer, String platform) =>
      answer is Map ? fromJson(answer[platform]) : const AppRelease();

  static AppRelease fromJson(Object? json) {
    if (json is! Map) return const AppRelease();
    int? build(Object? v) => v is int && v > 0 ? v : null;
    String? text(Object? v) => v is String && v.trim().isNotEmpty ? v : null;
    return AppRelease(
      latestBuild: build(json['latestBuild']),
      latestVersion: text(json['latestVersion']),
      minBuild: build(json['minBuild']),
      url: text(json['url']),
      fallbackUrl: text(json['fallbackUrl']),
    );
  }

  Map<String, Object?> toJson() => {
        'latestBuild': latestBuild,
        'latestVersion': latestVersion,
        'minBuild': minBuild,
        'url': url,
        'fallbackUrl': fallbackUrl,
      };

  /// "0.9.0 (47)", or just the build.
  String label() =>
      latestVersion == null ? '$latestBuild' : '$latestVersion ($latestBuild)';
}

enum UpdateLevel {
  /// This build is the newest (or the server doesn't know).
  none,

  /// A newer build exists: a discreet card, dismissable until the next.
  available,

  /// This build is below the minimum: a clear warning that can't be
  /// dismissed. Everything still works offline.
  required,
}

class UpdateState {
  const UpdateState(this.level, this.release);

  static const none = UpdateState(UpdateLevel.none, AppRelease());

  final UpdateLevel level;
  final AppRelease release;
}

/// [build] against [release]; [dismissed] is the latest build whose notice
/// was dismissed.
UpdateState updateState(int? build, AppRelease release, {int? dismissed}) {
  if (build == null || build <= 0) return UpdateState.none;
  final min = release.minBuild;
  if (min != null && build < min) {
    return UpdateState(UpdateLevel.required, release);
  }
  final latest = release.latestBuild;
  if (latest != null && latest > build && dismissed != latest) {
    return UpdateState(UpdateLevel.available, release);
  }
  return UpdateState.none;
}
