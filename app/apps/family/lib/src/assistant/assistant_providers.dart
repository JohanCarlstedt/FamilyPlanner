import 'dart:convert';
import 'dart:typed_data';

import 'package:family_crypto/family_crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/family_repository.dart';
import '../data/store_providers.dart';
import '../membership/membership.dart';
import 'assistant_session.dart';
import 'claude_client.dart';
import 'store_agenda.dart';

/// The family's Anthropic key on this phone: Keystore / Keychain, beside
/// the device secret, never synced and never sent to our server. Each
/// phone that uses the assistant is given the key on its own.
class AssistantKeyStore {
  AssistantKeyStore(this._store);

  static const _key = 'assistant.anthropic.v1';

  final SecretStore _store;

  Future<String?> load() async {
    final bytes = await _store.read(_key);
    return bytes == null ? null : utf8.decode(bytes);
  }

  Future<void> save(String apiKey) =>
      _store.write(_key, Uint8List.fromList(utf8.encode(apiKey.trim())));

  Future<void> clear() => _store.delete(_key);
}

final assistantKeyStoreProvider = Provider<AssistantKeyStore>(
  (ref) => AssistantKeyStore(ref.watch(secretStoreProvider)),
);

/// Whether this phone holds a key. The key itself stays in the store until
/// a request needs it.
final assistantKeyProvider =
    AsyncNotifierProvider<AssistantKeyController, bool>(
      AssistantKeyController.new,
    );

class AssistantKeyController extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async =>
      await ref.read(assistantKeyStoreProvider).load() != null;

  Future<void> save(String apiKey) async {
    await ref.read(assistantKeyStoreProvider).save(apiKey);
    state = const AsyncData(true);
  }

  Future<void> clear() async {
    await ref.read(assistantKeyStoreProvider).clear();
    state = const AsyncData(false);
  }
}

/// What the screen draws: a fresh list on every change.
class AssistantView {
  const AssistantView({
    this.entries = const [],
    this.busy = false,
    this.waiting = false,
  });

  final List<ChatEntry> entries;
  final bool busy;

  /// Cards are open: the conversation goes on once they are answered.
  final bool waiting;
}

/// The conversation on this phone. Kept in memory only, for as long as the
/// app runs: nothing said to the assistant is stored or synced.
final assistantProvider = NotifierProvider<AssistantController, AssistantView>(
  AssistantController.new,
);

class AssistantController extends Notifier<AssistantView> {
  AssistantSession? _session;

  @override
  AssistantView build() {
    ref.onDispose(() => _session?.client?.close());
    return const AssistantView();
  }

  Future<AssistantSession> _ready() async {
    final key = await ref.read(assistantKeyStoreProvider).load();
    final session =
        _session ??
        AssistantSession(
          agenda: StoreAgenda(
            await ref.read(familyStoreProvider.future),
            await ref.read(familyRepositoryProvider.future),
            me: ref.read(membershipProvider).value?.memberId,
          ),
          client: null,
          now: DateTime.now,
          timeZone: familyTimeZone,
          onChange: _mirror,
        );
    _session = session;
    if (key == null) {
      session.client?.close();
      session.client = null;
    } else if (session.client?.apiKey != key) {
      session.client?.close();
      session.client = ClaudeClient(apiKey: key);
    }
    return session;
  }

  void _mirror() {
    final s = _session;
    if (s == null) return;
    state = AssistantView(
      entries: List.of(s.entries),
      busy: s.busy,
      waiting: s.waiting,
    );
  }

  Future<void> send(String text) async => (await _ready()).send(text);

  Future<void> retry() async => (await _ready()).retry();

  Future<void> decide(ChatEntry entry, {required bool yes}) async {
    await (await _ready()).decide(entry, yes: yes);
    if (yes) ref.read(syncControllerProvider.notifier).syncNow();
  }

  /// Starts over: the next message begins a new conversation.
  void clear() {
    _session?.client?.close();
    _session = null;
    state = const AssistantView();
  }
}
