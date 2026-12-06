import 'package:domain/domain.dart';
import 'package:test/test.dart';

/// Whether this build is behind what the server announces
/// (`GET /v1/app/version`), and how firmly to say so — the same rules as
/// the Smart Trainer app.
void main() {
  final answer = {
    'ios': {
      'latestBuild': 47,
      'latestVersion': '0.9.0',
      'minBuild': 40,
      'url': 'itms-beta://beta.itunes.apple.com/v1/app/6814129348',
      'fallbackUrl': 'https://testflight.apple.com/',
    },
    'android': {
      'latestBuild': 46,
      'latestVersion': '0.8.0',
      'minBuild': null,
      'url': 'https://play.google.com/store/apps/details?id=x',
    },
  };

  group('reading the answer', () {
    test('each platform its own', () {
      final ios = AppRelease.forPlatform(answer, 'ios');
      expect(ios.latestBuild, 47);
      expect(ios.minBuild, 40);
      expect(ios.fallbackUrl, 'https://testflight.apple.com/');
      final android = AppRelease.forPlatform(answer, 'android');
      expect(android.latestBuild, 46);
      expect(android.minBuild, isNull);
      expect(android.fallbackUrl, isNull);
    });

    test('anything unexpected is no announcement, never an error', () {
      for (final odd in [
        null,
        'x',
        3,
        <String, Object?>{},
        {'ios': 'x'}
      ]) {
        expect(AppRelease.forPlatform(odd, 'ios').latestBuild, isNull);
      }
      expect(
        AppRelease.forPlatform({
          'ios': {'latestBuild': 'x', 'minBuild': -1},
        }, 'ios')
            .latestBuild,
        isNull,
      );
    });

    test('a label with the version when there is one', () {
      expect(AppRelease.forPlatform(answer, 'ios').label(), '0.9.0 (47)');
      expect(const AppRelease(latestBuild: 47).label(), '47');
    });

    test('kept as JSON and read back the same', () {
      final ios = AppRelease.forPlatform(answer, 'ios');
      final again = AppRelease.fromJson(ios.toJson());
      expect(again.latestBuild, 47);
      expect(again.latestVersion, '0.9.0');
      expect(again.url, ios.url);
    });
  });

  group('the state', () {
    final ios = AppRelease.forPlatform(answer, 'ios');

    test('nothing when this is the latest build, or newer', () {
      expect(updateState(47, ios).level, UpdateLevel.none);
      expect(updateState(48, ios).level, UpdateLevel.none);
      expect(updateState(45, const AppRelease()).level, UpdateLevel.none);
    });

    test('nothing when this build does not know its own number', () {
      expect(updateState(null, ios).level, UpdateLevel.none);
      expect(updateState(0, ios).level, UpdateLevel.none);
    });

    test('a newer build is available, until dismissed', () {
      expect(updateState(46, ios).level, UpdateLevel.available);
      expect(updateState(46, ios, dismissed: 47).level, UpdateLevel.none);
      // Dismissing 46 says nothing about 47.
      expect(updateState(45, ios, dismissed: 46).level, UpdateLevel.available);
    });

    test('below the minimum it is required, and cannot be dismissed', () {
      final state = updateState(39, ios, dismissed: 47);
      expect(state.level, UpdateLevel.required);
      expect(state.release.latestBuild, 47);
    });
  });

  group('where the install came from', () {
    test('read from the platform names', () {
      expect(InstallSource.fromName('play'), InstallSource.play);
      expect(InstallSource.fromName('testflight'), InstallSource.testFlight);
      expect(InstallSource.fromName('appstore'), InstallSource.appStore);
      expect(InstallSource.fromName('local'), InstallSource.local);
      expect(InstallSource.fromName(null), InstallSource.unknown);
      expect(InstallSource.fromName('amazon'), InstallSource.unknown);
    });

    test('only an install from the computer has nowhere to tap', () {
      expect(InstallSource.local.updatesFromComputer, isTrue);
      for (final s in [
        InstallSource.play,
        InstallSource.testFlight,
        InstallSource.appStore,
        InstallSource.unknown,
      ]) {
        expect(s.updatesFromComputer, isFalse);
      }
    });
  });
}
