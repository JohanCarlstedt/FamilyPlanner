import 'package:domain/domain.dart';
import 'package:family_data/family_data.dart';
import 'package:flutter_test/flutter_test.dart';

/// The kommun whose school breaks the family follows travels with the
/// family's settings, and changing something else keeps it.
void main() {
  FamilySettings roundTrip(FamilySettings s) =>
      SettingsPayload.read(SettingsPayload.write(settings: s).payload)
          .toDomain();

  test('chosen, it is kept; not chosen, there is none', () {
    expect(roundTrip(FamilySettings.defaults).municipality, isNull);
    final gbg = FamilySettings.defaults.copyWith(municipality: () => 'Göteborg');
    expect(roundTrip(gbg).municipality, 'Göteborg');
  });

  test('changing another setting keeps it', () {
    final gbg = FamilySettings.defaults.copyWith(municipality: () => 'Göteborg');
    expect(gbg.copyWith(jarSize: 12).municipality, 'Göteborg');
  });
}
