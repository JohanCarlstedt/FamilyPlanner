# The assistant

A chat on the phone that answers questions about the family calendar and
the dinner menu and proposes changes to them: "what's on Thursday?", "move
the dentist to 15:00", "pizza on Friday", or a whole week's dinners pasted
from a message.

Code: `apps/family/lib/src/assistant/` (loop, tools, store adapter, Claude
client) and `features/assistant/assistant_screen.dart`. Reached from the
Today app bar and More, by parents only for now.

## Where it runs, and why

Decided December 2026, from three options:

1. **The phone calls Claude with the family's own key.** Chosen.
2. Our server holds a key and relays. Simplest for families and billable as
   premium, but the relay would read every question and every event it
   looked up in plaintext. That breaks invariant 1, so it would need a
   change to the architecture document, not just to the code.
3. No language model at all: only the on-phone readers (quick capture,
   the week-menu reader, dictation). Private, but no free questions.

With option 1 our server is never in the path and invariant 1 stands as
written: the server sees nothing it did not see before. **Anthropic does
see what the conversation sends**: what the person writes, the member
names in the system prompt, and the events and meals the model asks for
with a tool. That is a third party reading family content, chosen by the
family when they enter their key, and the screen says so in plain words
before the first message. The store listings' data-safety answers must say
so too before this ships to the public.

The key is the family's, from their own account at console.anthropic.com,
and the cost lands there. It lives in the platform secure storage beside
the device secret (`AssistantKeyStore`, `SecretStore`), is never synced,
never sent to our server, and is deleted when the device leaves the family
(`Unbind`). Each phone that wants the assistant is given the key on its
own.

The conversation is kept in memory only, for as long as the app runs.

## What it may do

The tools are in `assistant_tools.dart`, deliberately few, like the command
allowlist: adding one is a decision about what a model may ask the phone
to do.

| Tool | Kind | Notes |
|---|---|---|
| `list_events` | read | Occurrences in a date range, wall-clock times in the family zone |
| `list_meals` | read | Planned meals with any recipe's ingredients |
| `create_event` | change | One-off event; participants by name, resolved to members |
| `update_event` | change | One-off events only |
| `delete_event` | change | One-off events only; soft delete, restorable |
| `add_meals` | change | Dinners by date, replacing that day's dinner |
| `list_shopping` | read | Active lists and what is still needed (or ordered) on each |
| `add_shopping_items` | change | Routed as the voice inbox routes: a thing for someone, or plainly a thing, to the things list in their size; food to the food list |
| `menu_to_list` | change | `FamilyStore.menuToList` over a date range; the card names meals without a recipe, and a range with none is refused |
| `list_actions` | read | Open to-dos, who for and when due |
| `create_action` | change | One-off to-dos only; reminders are planned by the phones on sync as for any to-do, so invariant 6 is the planner's as before |

Reads run at once. **Every change is a card** the person answers with
Save or Not now, and nothing is written before Save: the same rule as the
week-letter and homework confirm screens. Several changes in one turn
wait for every answer and go back to the model together. Writing
something instead of answering declines what is open.

Repeating events are refused with a message the model passes on: changing
one needs the scope choice (this occurrence, this and later, the series)
that the event screen already asks, and cancelling an occurrence has to
take its wakes and prep actions with it (invariant 6). The assistant does
not reimplement that; it sends the person to the event.

Everything the assistant writes goes through the same `FamilyStore` calls
as the screens, so it is sealed, queued and synced the same way, and
edits start from the stored payload so unknown fields survive
(invariant 3).

## A pasted week menu

A message that reads as a week menu (`WeekMenu.read` in domain: three or
more days, or two with ingredients) never goes to the model. The phone
reads it, shows the dinners on a card with what each replaces, and on Save
writes a recipe per dish (ingredients, portions, time, and the method kept
in the recipe's notes, since this method is the family's own and not a
site's) and the dinner on its date. This works without a key.

A dish with the same name as a recipe the family has reuses that recipe.

## The API call

Raw HTTP (`claude_client.dart`; there is no Dart SDK): `claude-opus-5-5`,
effort `medium`, `fallbacks: "default"` with the
`server-side-fallback-2026-07-01` beta so a declined request is retried on
a suitable model inside the same call, and top-level prompt caching for the
system prompt and tools. Assistant turns go back unchanged, thinking blocks
included. At most eight calls per thing the person says.

## Not done yet

- Children and teens: they would need the permission rules (requests for
  kids, own events only) applied to every change. Parents only until then.
- Streaming replies; a reply now arrives whole.
- Homework, and repeating chores: no tools for them yet.
- Week letters in the chat (docs/assistant-plan.md, step 3): needs the
  data-safety wording first, since a pasted letter would go to Anthropic.
- Gating behind premium: the family pays Anthropic directly, so there is
  nothing for us to charge for unless option 2 is ever taken.
