/// A rough "home in about N minutes" for the on-my-way message, without a
/// routing provider (roadmap: travel estimates wait on one whose licence
/// allows caching). The sender sees it and can change it before sending,
/// which is why rough is enough.
///
/// The straight line is stretched by [detour] for roads and driven at
/// [kmh], with [startMinutes] to get going, rounded up to five minutes.
/// Null when [metres] is within [atHome]: there is nothing to say.
int? minutesHome(
  double metres, {
  double detour = 1.3,
  double kmh = 40,
  int startMinutes = 3,
  double atHome = 250,
}) {
  if (metres <= atHome) return null;
  final minutes = metres * detour / 1000 / kmh * 60 + startMinutes;
  final rounded = (minutes / 5).ceil() * 5;
  return rounded < 5 ? 5 : rounded;
}
