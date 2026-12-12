import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../assistant/assistant_providers.dart';
import '../../assistant/assistant_session.dart';
import '../../assistant/assistant_tools.dart';
import '../../assistant/claude_client.dart';
import '../../common/dictation.dart';
import '../../common/l10n.dart';

/// Talk to the family's calendar and menu (docs/assistant.md): "what's on
/// Thursday?", "move the dentist to 15:00", or a pasted week of dinners.
/// Every change arrives as a card and is saved only on yes.
class AssistantScreen extends ConsumerStatefulWidget {
  const AssistantScreen({super.key});

  static const path = '/assistant';

  @override
  ConsumerState<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends ConsumerState<AssistantScreen> {
  final _text = TextEditingController();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send([String? spoken]) async {
    final text = spoken ?? _text.text;
    // Busy: kept in the field, to send once the answer is in.
    if (text.trim().isEmpty || ref.read(assistantProvider).busy) return;
    _text.clear();
    await ref.read(assistantProvider.notifier).send(text);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final view = ref.watch(assistantProvider);
    final hasKey = ref.watch(assistantKeyProvider).value ?? false;

    ref.listen(assistantProvider, (_, _) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(
            _scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
          );
        }
      });
    });

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.assistantTitle),
        actions: [
          IconButton(
            tooltip: l10n.assistantNewConversation,
            icon: const Icon(Icons.add_comment_outlined),
            onPressed: view.entries.isEmpty
                ? null
                : ref.read(assistantProvider.notifier).clear,
          ),
          IconButton(
            tooltip: l10n.assistantKeyTitle,
            icon: Icon(hasKey ? Icons.key : Icons.key_off_outlined),
            onPressed: () => _editKey(context),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: view.entries.isEmpty
                ? _Intro(hasKey: hasKey, onAddKey: () => _editKey(context))
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.all(12),
                    itemCount: view.entries.length + (view.busy ? 1 : 0),
                    itemBuilder: (context, i) => i == view.entries.length
                        ? const Padding(
                            padding: EdgeInsets.all(12),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: SizedBox.square(
                                dimension: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            ),
                          )
                        : _Entry(
                            entry: view.entries[i],
                            onAddKey: () => _editKey(context),
                          ),
                  ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _text,
                      minLines: 1,
                      maxLines: 6,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(
                        hintText: l10n.assistantHint,
                        border: const OutlineInputBorder(),
                      ).withDictation(_text, onDone: _send),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    tooltip: l10n.assistantSend,
                    onPressed: view.busy ? null : _send,
                    icon: const Icon(Icons.send),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _editKey(BuildContext context) =>
      showDialog<void>(context: context, builder: (_) => const _KeyDialog());
}

class _Intro extends StatelessWidget {
  const _Intro({required this.hasKey, required this.onAddKey});

  final bool hasKey;
  final VoidCallback onAddKey;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Icon(Icons.auto_awesome, size: 40, color: theme.colorScheme.primary),
        const SizedBox(height: 16),
        Text(l10n.assistantEmpty, style: theme.textTheme.bodyLarge),
        const SizedBox(height: 16),
        Text(l10n.assistantPrivacy, style: theme.textTheme.bodySmall),
        if (!hasKey) ...[
          const SizedBox(height: 24),
          Text(l10n.assistantNoKey),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonalIcon(
              onPressed: onAddKey,
              icon: const Icon(Icons.key),
              label: Text(l10n.assistantKeyAdd),
            ),
          ),
        ],
      ],
    );
  }
}

class _Entry extends ConsumerWidget {
  const _Entry({required this.entry, required this.onAddKey});

  final ChatEntry entry;
  final VoidCallback onAddKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final controller = ref.read(assistantProvider.notifier);
    switch (entry) {
      case UserEntry(:final text):
        return _Bubble(text: text, mine: true);
      case ReplyEntry(:final text):
        return _Bubble(text: text, mine: false);
      case final ProposalEntry p:
        return _Card(
          title: switch (p.call) {
            CreateEvent() => l10n.assistantProposeCreate,
            UpdateEvent() => l10n.assistantProposeUpdate,
            DeleteEvent() => l10n.assistantProposeDelete,
            AddMeals() => l10n.assistantProposeMeals,
            AddShoppingItems() => l10n.assistantProposeShopping,
            CreateAction() => l10n.assistantProposeAction,
            MenuToList(:final plan) => l10n.assistantProposeMenuToList(
              plan?.listName ?? '',
            ),
            ListEvents() ||
            ListMeals() ||
            ListShopping() ||
            ListActions() => '',
          },
          lines: _proposalLines(context, p),
          decision: p.decision,
          error: p.error,
          onDecide: (yes) => controller.decide(p, yes: yes),
        );
      case final MenuEntry m:
        return _Card(
          title: l10n.assistantMenuFound(m.meals.length),
          lines: [
            for (final meal in m.meals)
              _mealLine(context, meal, m.replaces[meal.date]),
          ],
          decision: m.decision,
          error: m.error,
          onDecide: (yes) => controller.decide(m, yes: yes),
        );
      case NoticeEntry(:final kind, :final failure, :final message):
        final text = switch (kind) {
          NoticeKind.noKey => l10n.assistantNoKey,
          NoticeKind.refused => l10n.assistantRefused,
          NoticeKind.cutShort => l10n.assistantCutShort,
          NoticeKind.tooManySteps => l10n.assistantTooManySteps,
          NoticeKind.failed => switch (failure) {
            ClaudeFailure.offline => l10n.assistantFailedOffline,
            ClaudeFailure.badKey => l10n.assistantFailedBadKey,
            ClaudeFailure.billing => l10n.assistantFailedBilling,
            ClaudeFailure.rateLimited ||
            ClaudeFailure.overloaded => l10n.assistantFailedBusy,
            _ => l10n.assistantFailedOther(message ?? ''),
          },
        };
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              Icon(
                Icons.info_outline,
                size: 18,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(child: Text(text, style: theme.textTheme.bodySmall)),
              if (kind == NoticeKind.noKey || failure == ClaudeFailure.badKey)
                TextButton(
                  onPressed: onAddKey,
                  child: Text(l10n.assistantKeyAdd),
                )
              else if (kind == NoticeKind.failed)
                TextButton(
                  onPressed: controller.retry,
                  child: Text(l10n.assistantRetry),
                ),
            ],
          ),
        );
    }
  }

  static String _day(DateTime d) =>
      DateFormat.MMMEd().format(DateTime(d.year, d.month, d.day));

  static String _time(DateTime t) =>
      DateFormat.Hm().format(DateTime(2000, 1, 1, t.hour, t.minute));

  static String _when(DateTime start, DateTime end) =>
      '${_day(start)} ${_time(start)}–${_time(end)}';

  List<String> _proposalLines(BuildContext context, ProposalEntry p) {
    final l10n = context.l10n;
    switch (p.call) {
      case CreateEvent(:final draft):
        final end = draft.start.add(Duration(minutes: draft.minutes));
        return [
          draft.title,
          _when(draft.start, end),
          ?draft.location,
          if (p.who.isNotEmpty) l10n.assistantWho(p.who.join(', ')),
          ?draft.notes,
        ];
      case UpdateEvent(:final change):
        final before = p.before!;
        final date = change.date ?? before.start;
        final (h, m) = change.time ?? (before.start.hour, before.start.minute);
        final start = DateTime.utc(date.year, date.month, date.day, h, m);
        final length = change.minutes == null
            ? before.end.difference(before.start)
            : Duration(minutes: change.minutes!);
        return [
          '${before.title} · ${_when(before.start, before.end)}',
          '→ ${change.title ?? before.title} · '
              '${_when(start, start.add(length))}',
          if (change.location case final l?) '→ $l',
          ?change.notes,
        ];
      case DeleteEvent():
        final before = p.before!;
        return [before.title, _when(before.start, before.end)];
      case AddMeals(:final meals):
        return [
          for (final m in meals) _mealLine(context, m, p.replaces[m.date]),
        ];
      case AddShoppingItems(:final planned):
        return [
          for (final i in planned)
            [i.text, ?i.memberName, ?i.size, '→ ${i.listName}'].join(' · '),
        ];
      case MenuToList(:final plan):
        return [
          ...plan!.meals,
          if (plan.withoutRecipe.isNotEmpty)
            l10n.assistantNoRecipe(plan.withoutRecipe.join(', ')),
        ];
      case CreateAction(:final draft, :final memberName):
        return [
          draft.title,
          if (draft.due case final due?) '${_day(due)} ${_time(due)}',
          if (memberName != null) l10n.assistantWho(memberName),
        ];
      case ListEvents() || ListMeals() || ListShopping() || ListActions():
        return const [];
    }
  }

  static String _mealLine(BuildContext context, MealDraft m, String? before) {
    final l10n = context.l10n;
    return [
      '${_day(m.date)}: ${m.title}',
      if (m.ingredients.isNotEmpty)
        l10n.assistantIngredients(m.ingredients.length),
      if (before != null && before != m.title) l10n.assistantReplaces(before),
    ].join(' · ');
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.text, required this.mine});

  final String text;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.85,
        ),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: mine ? scheme.primaryContainer : scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(14),
        ),
        // Long pastes stay readable: a week menu is many lines.
        child: SelectableText(
          text.length > 1200 ? '${text.substring(0, 1200)}…' : text,
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({
    required this.title,
    required this.lines,
    required this.decision,
    required this.error,
    required this.onDecide,
  });

  final String title;
  final List<String> lines;
  final Decision decision;
  final String? error;
  final void Function(bool yes) onDecide;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleSmall),
            const SizedBox(height: 6),
            for (final line in lines)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(line),
              ),
            const SizedBox(height: 4),
            switch (decision) {
              Decision.pending => Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => onDecide(false),
                    child: Text(l10n.assistantDecline),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => onDecide(true),
                    child: Text(l10n.assistantApprove),
                  ),
                ],
              ),
              Decision.approved => _Status(Icons.check, l10n.assistantApproved),
              Decision.declined => _Status(Icons.close, l10n.assistantDeclined),
              Decision.failed => _Status(
                Icons.error_outline,
                l10n.assistantFailedSave(error ?? ''),
              ),
            },
          ],
        ),
      ),
    );
  }
}

class _Status extends StatelessWidget {
  const _Status(this.icon, this.text);

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(icon, size: 16, color: style?.color),
          const SizedBox(width: 6),
          Expanded(child: Text(text, style: style)),
        ],
      ),
    );
  }
}

/// The family's Anthropic key for this phone. Never shown again once
/// saved: it can be replaced or removed, not read.
class _KeyDialog extends ConsumerStatefulWidget {
  const _KeyDialog();

  @override
  ConsumerState<_KeyDialog> createState() => _KeyDialogState();
}

class _KeyDialogState extends ConsumerState<_KeyDialog> {
  final _key = TextEditingController();

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final hasKey = ref.watch(assistantKeyProvider).value ?? false;
    final keys = ref.read(assistantKeyProvider.notifier);
    return AlertDialog(
      title: Text(l10n.assistantKeyTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.assistantKeyExplain),
          const SizedBox(height: 12),
          TextField(
            controller: _key,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: l10n.assistantKeyField,
              hintText: hasKey ? l10n.assistantKeySaved : 'sk-ant-…',
            ),
          ),
        ],
      ),
      actions: [
        if (hasKey)
          TextButton(
            onPressed: () async {
              await keys.clear();
              if (context.mounted) Navigator.pop(context);
            },
            child: Text(l10n.assistantKeyRemove),
          ),
        FilledButton(
          onPressed: () async {
            if (_key.text.trim().isEmpty) return;
            await keys.save(_key.text);
            if (context.mounted) Navigator.pop(context);
          },
          child: Text(l10n.assistantKeySave),
        ),
      ],
    );
  }
}
