import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/billing/premium_screen.dart';
import '../features/actions/actions_screen.dart';
import '../features/actions/recurring_screen.dart';
import '../features/away/away_screen.dart';
import '../features/school_breaks/school_breaks_screen.dart';
import '../features/chat/chat_screen.dart';
import '../features/custody/custody_screen.dart';
import '../features/devices/add_device_screen.dart';
import '../features/devices/trusted_devices_screen.dart';
import '../features/events/event_detail_screen.dart';
import '../features/events/new_event_screen.dart';
import '../features/events/occurrence_editing.dart';
import '../features/homework/homework_screen.dart';
import '../features/kitchen/kitchen_screen.dart';
import '../features/map/map_screen.dart';
import '../features/passwords/passwords_screen.dart';
import '../features/members/members_screen.dart';
import '../features/more/more_screen.dart';
import '../features/more/recently_deleted_screen.dart';
import '../features/onboarding/create_family_screen.dart';
import '../features/onboarding/first_run_guide.dart';
import '../features/integrations/linked_calendars_screen.dart';
import '../features/homework/week_letter_screen.dart';
import '../features/integrations/phone_calendars_screen.dart';
import '../features/integrations/school_plans_screen.dart';
import '../features/people/celebrations_screen.dart';
import '../features/people/wishlists_screen.dart';
import '../features/polls/polls_screen.dart';
import '../features/places/places_screen.dart';
import '../features/recovery/recover_screen.dart';
import '../features/recovery/recovered_screen.dart';
import '../features/recovery/recovery_kit_flow.dart';
import '../features/onboarding/join_family_screen.dart';
import '../features/onboarding/setup_progress.dart';
import '../features/onboarding/setup_screen.dart';
import '../features/onboarding/starting_screen.dart';
import '../features/onboarding/welcome_screen.dart';
import '../features/review/weekly_review_screen.dart';
import '../features/search/search_screen.dart';
import '../features/assistant/assistant_screen.dart';
import '../features/settings/family_settings_screen.dart';
import '../features/shopping/ica_screen.dart';
import '../features/shopping/ideas_screen.dart';
import '../features/shopping/menu_screen.dart';
import '../features/shopping/recipes_screen.dart';
import '../features/shopping/shopping_screen.dart';
import '../features/shopping/staples_screen.dart';
import '../features/today/today_screen.dart';
import '../features/week/week_screen.dart';
import '../membership/membership.dart';
import '../shell/adaptive_shell.dart';
import 'tab_navigators.dart';

final routerProvider = Provider<GoRouter>((ref) {
  // Re-run the redirect whenever membership changes: creating or joining a
  // family moves this device from onboarding into the app.
  final membershipChanged = ValueNotifier(0);
  ref.listen(membershipProvider, (_, _) => membershipChanged.value++);
  ref.listen(setupProgressProvider, (_, _) => membershipChanged.value++);
  ref.listen(guideSeenProvider, (_, _) => membershipChanged.value++);
  ref.onDispose(membershipChanged.dispose);

  final router = GoRouter(
    initialLocation: TodayScreen.path,
    refreshListenable: membershipChanged,
    redirect: (context, state) {
      final location = state.matchedLocation;
      final onboarding = location.startsWith(WelcomeScreen.path);
      // Setup unfinished: back to it, except for what it opens itself.
      final setupPending =
          ref.read(setupProgressProvider).value?.pending ?? false;
      final fromSetup =
          location == SetupScreen.path ||
          location == '${TodayScreen.path}/${NewEventScreen.segment}';
      // Shown once per device, after any setup and before the app. Only
      // when the answer is actually known: null means the preferences have
      // not been read yet, and guessing "not seen" would flash the guide
      // at someone who has already dismissed it.
      final guideSeen = ref.read(guideSeenProvider).value;
      return switch (ref.read(membershipProvider)) {
        // Not in a family yet: everything leads to onboarding.
        AsyncData(value: null) => onboarding ? null : WelcomeScreen.path,
        // A wall tablet shows the display and nothing else: it is a shared
        // surface, not a member's phone (architecture doc §4).
        AsyncData(value: final m?) when m.isKitchen =>
          location == KitchenScreen.path ? null : KitchenScreen.path,
        // In a family: onboarding is behind us.
        AsyncData() when setupPending => fromSetup ? null : SetupScreen.path,
        // A device that joined a family never saw setup, so without this it
        // arrived on Today with nothing explained — which is most of the
        // household, and everyone a stranger invites.
        AsyncData() when guideSeen == false =>
          location == FirstRunGuide.path ? null : FirstRunGuide.path,
        AsyncData() =>
          onboarding ||
                  location == StartingScreen.path ||
                  location == FirstRunGuide.path
              ? TodayScreen.path
              : null,
        // Loading, or the stored identity can't be read.
        _ => location == StartingScreen.path ? null : StartingScreen.path,
      };
    },
    routes: [
      GoRoute(
        path: StartingScreen.path,
        builder: (context, state) => const StartingScreen(),
      ),
      GoRoute(
        path: RecoveredScreen.path,
        builder: (context, state) => RecoveredScreen(
          kitDeviceId: state.uri.queryParameters['kit'] ?? '',
        ),
      ),
      GoRoute(
        path: SetupScreen.path,
        builder: (context, state) => const SetupScreen(),
      ),
      GoRoute(
        path: FirstRunGuide.path,
        builder: (context, state) => const FirstRunGuide(),
      ),
      GoRoute(
        path: WelcomeScreen.path,
        builder: (context, state) => const WelcomeScreen(),
        routes: [
          GoRoute(
            path: CreateFamilyScreen.segment,
            builder: (context, state) => const CreateFamilyScreen(),
          ),
          GoRoute(
            path: JoinFamilyScreen.segment,
            builder: (context, state) => const JoinFamilyScreen(),
          ),
          GoRoute(
            path: RecoverScreen.segment,
            builder: (context, state) => const RecoverScreen(),
          ),
        ],
      ),
      // One branch per destination so each tab keeps its own stack.
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => AdaptiveShell(shell: shell),
        branches: [
          StatefulShellBranch(
            navigatorKey: tabNavigators[0],
            routes: [
              GoRoute(
                path: TodayScreen.path,
                builder: (context, state) => const TodayScreen(),
                routes: [
                  GoRoute(
                    path: NewEventScreen.segment,
                    builder: (context, state) => const NewEventScreen(),
                  ),
                ],
              ),
            ],
          ),
          // The week gets its own new-event route rather than reusing
          // Today's: each tab keeps its own stack, so pushing Today's would
          // take you out of the week you were looking at.
          StatefulShellBranch(
            navigatorKey: tabNavigators[1],
            routes: [
              GoRoute(
                path: WeekScreen.path,
                builder: (context, state) => const WeekScreen(),
                routes: [
                  GoRoute(
                    path: NewEventScreen.segment,
                    builder: (context, state) => NewEventScreen(
                      // The day tapped, or the week being viewed.
                      at: _instant(state.uri.queryParameters['at']),
                    ),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            navigatorKey: tabNavigators[2],
            routes: [
              GoRoute(
                path: ChatScreen.path,
                builder: (context, state) => const ChatScreen(),
                routes: [
                  GoRoute(
                    path: '${ThreadScreen.segment}/:group',
                    builder: (context, state) =>
                        ThreadScreen(group: state.pathParameters['group']!),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            navigatorKey: tabNavigators[3],
            routes: [
              GoRoute(
                path: ShoppingScreen.path,
                builder: (context, state) => const ShoppingScreen(),
                routes: [
                  GoRoute(
                    path: RecipesScreen.segment,
                    builder: (context, state) => const RecipesScreen(),
                  ),
                  GoRoute(
                    path: MenuScreen.segment,
                    builder: (context, state) => MenuScreen(
                      showing: MenuScreen.dayFrom(
                        state.uri.queryParameters['day'],
                      ),
                    ),
                    routes: [
                      GoRoute(
                        path: IdeasScreen.segment,
                        builder: (context, state) => const IdeasScreen(),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: StaplesScreen.segment,
                    builder: (context, state) => const StaplesScreen(),
                  ),
                  GoRoute(
                    path: IcaScreen.segment,
                    builder: (context, state) => const IcaScreen(),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            navigatorKey: tabNavigators[4],
            routes: [
              GoRoute(
                path: MoreScreen.path,
                builder: (context, state) => const MoreScreen(),
                routes: [
                  GoRoute(
                    path: AddDeviceScreen.segment,
                    builder: (context, state) => const AddDeviceScreen(),
                  ),
                  GoRoute(
                    path: FamilySettingsScreen.segment,
                    builder: (context, state) => const FamilySettingsScreen(),
                  ),
                  GoRoute(
                    path: TrustedDevicesScreen.segment,
                    builder: (context, state) => const TrustedDevicesScreen(),
                  ),
                  GoRoute(
                    path: RecoveryKitScreen.segment,
                    builder: (context, state) => const RecoveryKitScreen(),
                  ),
                  GoRoute(
                    path: MembersScreen.segment,
                    builder: (context, state) => const MembersScreen(),
                  ),
                  GoRoute(
                    path: ActionsScreen.segment,
                    builder: (context, state) => const ActionsScreen(),
                    routes: [
                      GoRoute(
                        path: RecurringScreen.segment,
                        builder: (context, state) => const RecurringScreen(),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: PasswordsScreen.segment,
                    builder: (context, state) => const PasswordsScreen(),
                  ),
                  // Also under More: the Shopping tab is not the only way in.
                  GoRoute(
                    path: RecipesScreen.segment,
                    builder: (context, state) => const RecipesScreen(),
                  ),
                  GoRoute(
                    path: MapScreen.segment,
                    builder: (context, state) => MapScreen(
                      focus: state.uri.queryParameters[MapScreen.memberParam],
                    ),
                  ),
                  GoRoute(
                    path: CustodyScreen.segment,
                    builder: (context, state) => const CustodyScreen(),
                  ),
                  GoRoute(
                    path: AwayScreen.segment,
                    builder: (context, state) => const AwayScreen(),
                  ),
                  GoRoute(
                    path: SchoolBreaksScreen.segment,
                    builder: (context, state) => const SchoolBreaksScreen(),
                  ),
                  GoRoute(
                    path: HomeworkScreen.segment,
                    builder: (context, state) => const HomeworkScreen(),
                    routes: [
                      GoRoute(
                        path: WeekLetterScreen.segment,
                        builder: (context, state) => WeekLetterScreen(
                          // A document shared into the app arrives as a
                          // path; pasted text arrives as itself.
                          file: switch (state.uri.queryParameters['file']) {
                            final path? => File(path),
                            null => null,
                          },
                          text: state.uri.queryParameters['text'],
                          link: state.uri.queryParameters['link'],
                        ),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: CelebrationsScreen.segment,
                    builder: (context, state) => const CelebrationsScreen(),
                  ),
                  GoRoute(
                    path: WeeklyReviewScreen.segment,
                    builder: (context, state) => const WeeklyReviewScreen(),
                  ),
                  GoRoute(
                    path: LinkedCalendarsScreen.segment,
                    builder: (context, state) => const LinkedCalendarsScreen(),
                  ),
                  GoRoute(
                    path: SchoolPlansScreen.segment,
                    builder: (context, state) => const SchoolPlansScreen(),
                  ),
                  GoRoute(
                    path: PollsScreen.segment,
                    builder: (context, state) => const PollsScreen(),
                  ),
                  GoRoute(
                    path: WishlistsScreen.segment,
                    builder: (context, state) => const WishlistsScreen(),
                  ),
                  GoRoute(
                    path: PremiumScreen.segment,
                    builder: (context, state) => const PremiumScreen(),
                  ),
                  GoRoute(
                    path: PhoneCalendarsScreen.segment,
                    builder: (context, state) => const PhoneCalendarsScreen(),
                  ),
                  GoRoute(
                    path: PlacesScreen.segment,
                    builder: (context, state) => const PlacesScreen(),
                  ),
                  GoRoute(
                    path: RecentlyDeletedScreen.segment,
                    builder: (context, state) => const RecentlyDeletedScreen(),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: SearchScreen.path,
        builder: (context, state) => const SearchScreen(),
      ),
      GoRoute(
        path: AssistantScreen.path,
        builder: (context, state) => const AssistantScreen(),
      ),
      GoRoute(
        path: EventDetailScreen.path,
        builder: (context, state) => EventDetailScreen(
          eventId: state.pathParameters['id']!,
          at: _instant(state.uri.queryParameters['at']),
        ),
      ),
      GoRoute(
        path: NewEventScreen.editPath,
        builder: (context, state) => NewEventScreen(
          eventId: state.pathParameters['id'],
          at: _instant(state.uri.queryParameters['at']),
          scope:
              EditScope.values
                  .where((v) => v.name == state.uri.queryParameters['scope'])
                  .firstOrNull ??
              EditScope.series,
        ),
      ),
      // The kitchen display is its own route outside the shell: a
      // device-scoped session, not a member login (architecture doc §4).
      GoRoute(
        path: KitchenScreen.path,
        builder: (context, state) => const KitchenScreen(),
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});

/// A UTC instant from a query parameter, or null.
DateTime? _instant(String? iso) =>
    iso == null ? null : DateTime.tryParse(iso)?.toUtc();
