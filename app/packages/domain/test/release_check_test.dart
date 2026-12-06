import 'package:domain/domain.dart';
import 'package:test/test.dart';

/// Whether this install is behind the release the family's server
/// announces, where the newer one comes from, and when to say so.
void main() {
  final announced = {
    'build': 47,
    'version': '0.9.0',
    'notes': {
      '47': {'en-GB': 'Updates are announced.', 'sv': 'Uppdateringar visas.'},
      '46': {'en-GB': 'The assistant.', 'sv': 'Assistenten.'},
      '45': {'en-GB': 'Dictation.', 'sv': 'Diktering.'},
    },
  };

  group('reading what the server announces', () {
    test('build, version and notes', () {
      final latest = LatestRelease.parse(announced)!;
      expect(latest.build, 47);
      expect(latest.version, '0.9.0');
      expect(latest.notes[46]!['sv'], 'Assistenten.');
    });

    test('anything malformed is no announcement, never an error', () {
      expect(LatestRelease.parse(null), isNull);
      expect(LatestRelease.parse('47'), isNull);
      expect(LatestRelease.parse({'version': '0.9.0'}), isNull);
      expect(LatestRelease.parse({'build': 'x', 'version': '1'}), isNull);
      expect(
        LatestRelease.parse({'build': 47, 'version': '0.9.0', 'notes': 3})!
            .notes,
        isEmpty,
      );
    });
  });

  group('the offer', () {
    final latest = LatestRelease.parse(announced)!;

    test('none when this install is current, or ahead', () {
      for (final build in [47, 48]) {
        expect(
          UpdateOffer.from(
            currentBuild: build,
            latest: latest,
            source: InstallSource.play,
          ),
          isNull,
        );
      }
      expect(
        UpdateOffer.from(
          currentBuild: 46,
          latest: null,
          source: InstallSource.play,
        ),
        isNull,
      );
    });

    test('the notes of every build since this one, newest first', () {
      final offer = UpdateOffer.from(
        currentBuild: 45,
        latest: latest,
        source: InstallSource.play,
      )!;
      expect([for (final (b, _) in offer.notes('sv')) b], [47, 46]);
      expect(offer.notes('sv').first.$2, 'Uppdateringar visas.');
      expect(offer.notes('de').first.$2, 'Updates are announced.');
    });

    test('the way to it follows where this install came from', () {
      UpdateRoute routeFor(InstallSource s) => UpdateOffer.from(
            currentBuild: 46,
            latest: latest,
            source: s,
          )!
              .route;
      expect(routeFor(InstallSource.play), UpdateRoute.playStore);
      expect(routeFor(InstallSource.appStore), UpdateRoute.appStore);
      expect(routeFor(InstallSource.testFlight), UpdateRoute.testFlight);
      // A child's phone, installed from the Mac: there is nothing to tap,
      // only someone to ask.
      expect(routeFor(InstallSource.local), UpdateRoute.fromComputer);
      expect(routeFor(InstallSource.unknown), UpdateRoute.fromComputer);
    });

    test('read from the platform names', () {
      expect(InstallSource.fromName('play'), InstallSource.play);
      expect(InstallSource.fromName('testflight'), InstallSource.testFlight);
      expect(InstallSource.fromName('appstore'), InstallSource.appStore);
      expect(InstallSource.fromName('local'), InstallSource.local);
      expect(InstallSource.fromName(null), InstallSource.unknown);
      expect(InstallSource.fromName('amazon'), InstallSource.unknown);
    });
  });

  group('saying so on opening', () {
    final now = DateTime.utc(2026, 12, 7, 8);

    test('a build never mentioned is mentioned at once', () {
      expect(
        UpdateOffer.shouldAnnounce(
          build: 47,
          lastBuild: null,
          lastAt: null,
          now: now,
        ),
        isTrue,
      );
      expect(
        UpdateOffer.shouldAnnounce(
          build: 47,
          lastBuild: 46,
          lastAt: now.subtract(const Duration(minutes: 1)),
          now: now,
        ),
        isTrue,
      );
    });

    test('the same build again only after a day', () {
      bool after(Duration d) => UpdateOffer.shouldAnnounce(
            build: 47,
            lastBuild: 47,
            lastAt: now.subtract(d),
            now: now,
          );
      expect(after(const Duration(hours: 2)), isFalse);
      expect(after(const Duration(hours: 23, minutes: 59)), isFalse);
      expect(after(const Duration(hours: 24)), isTrue);
    });
  });
}
