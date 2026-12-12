import 'package:domain/domain.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../common/l10n.dart';
import '../../data/family_repository.dart';
import '../../chat/chat_providers.dart';

/// "On my way home, there about 17:40" to the family thread, an ordinary
/// chat message, end-to-end encrypted like any other.
///
/// The time is a guess from where the phone is now to the home place, as
/// the crow flies (`minutesHome`): no routing provider is asked, so the
/// trip goes nowhere but the family's own devices. The sender sees the
/// guess as a pre-picked choice and can change it, or send no time.
/// Asking for a position only happens here, after the tap, and only if
/// the phone already lets the app have one: this never prompts.
Future<void> showOnMyWay(BuildContext context, WidgetRef ref) async {
  final home = (ref.read(placesProvider).value ?? const <Place>[])
      .where((p) => p.isHome && p.location != null)
      .firstOrNull
      ?.location;
  final minutes = await showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    builder: (context) => _OnMyWaySheet(home: home),
  );
  if (minutes == null || !context.mounted) return;

  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.of(context);
  final String text;
  if (minutes == 0) {
    text = l10n.onMyWay;
  } else {
    final at = tz.TZDateTime.now(tz.getLocation(familyTimeZone))
        .add(Duration(minutes: minutes));
    final hh = at.hour.toString().padLeft(2, '0');
    final mm = at.minute.toString().padLeft(2, '0');
    text = l10n.onMyWayMessage('$hh:$mm');
  }
  try {
    final chat = await ref.read(familyChatProvider.future);
    await chat.send(text);
    messenger.showSnackBar(SnackBar(content: Text(l10n.onMyWaySent)));
  } catch (_) {
    messenger.showSnackBar(SnackBar(content: Text(l10n.sendFailed)));
  }
}

/// The choices, in minutes; 0 is "no time".
const onMyWayChoices = [5, 10, 15, 20, 30, 45, 60];

/// The choice nearest [estimate], rounding up: better home early than
/// late against what was said.
int nearestChoice(int estimate) =>
    onMyWayChoices.firstWhere((c) => c >= estimate, orElse: () => 60);

class _OnMyWaySheet extends StatefulWidget {
  const _OnMyWaySheet({required this.home});

  final GeoPoint? home;

  @override
  State<_OnMyWaySheet> createState() => _OnMyWaySheetState();
}

class _OnMyWaySheetState extends State<_OnMyWaySheet> {
  int _minutes = 15;
  bool _estimated = false;

  @override
  void initState() {
    super.initState();
    _estimate();
  }

  Future<void> _estimate() async {
    final home = widget.home;
    if (home == null) return;
    try {
      final permission = await Geolocator.checkPermission();
      if (permission != LocationPermission.always &&
          permission != LocationPermission.whileInUse) {
        return;
      }
      final at = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 8),
        ),
      );
      final m = minutesHome(
        distanceMeters(GeoPoint(at.latitude, at.longitude), home),
      );
      if (m == null || !mounted) return;
      setState(() {
        _minutes = nearestChoice(m);
        _estimated = true;
      });
    } catch (_) {
      // No fix in time, or none at all: the default stands.
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.onMyWay, style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              _estimated
                  ? '${l10n.onMyWayTo} ${l10n.onMyWayEstimated}'
                  : l10n.onMyWayTo,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final m in onMyWayChoices)
                  ChoiceChip(
                    label: Text(l10n.onMyWayMinutes(m)),
                    selected: _minutes == m,
                    onSelected: (_) => setState(() => _minutes = m),
                  ),
                ChoiceChip(
                  label: Text(l10n.onMyWayNoEta),
                  selected: _minutes == 0,
                  onSelected: (_) => setState(() => _minutes = 0),
                ),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                icon: const Icon(Icons.send),
                label: Text(l10n.send),
                onPressed: () => Navigator.pop(context, _minutes),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
