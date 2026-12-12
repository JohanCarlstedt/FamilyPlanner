# The assistant: what comes next

A plan, December 2026. Steps 1, 2, 4 (to-dos, not homework) and 6 were
built for 0.9.0; step 1 without the domain preview, see below. Builds on docs/assistant.md; the rules there hold for
every step: reads run at once, every change is a card saved only on yes,
everything is written through `FamilyStore`, and the tool list stays short on
purpose. Each new tool is a decision, named here with its reason.

## Order

| # | Step | Why this order |
|---|---|---|
| 1 | Menu to shopping list | Nearly all of it exists (`FamilyStore.menuToList`) |
| 2 | Shopping and things lists | Small tools, same card as meals |
| 3 | Week letter in the chat | Where a language model earns its keep |
| 4 | Actions and homework | Needs invariant 6 thought through |
| 5 | Streaming replies | Felt speed on a phone |
| 6 | The week at a glance | Read-only, low risk, good demo |

Children and teens using the assistant stays out of this plan: it needs the
permission rules applied per tool, and is its own piece of work.

## 1. Menu to shopping list

"Lägg in det som behövs för veckans middagar."

`menuToList(listId, from, until, defaultServings)` already does the work
deterministically: each meal's recipes at the meal's portions, merged into
what is still needed, with a source per share so running it again changes
only what changed. The model should not do arithmetic on ingredients; it
should call this.

- Tool `sync_menu_to_list` (change): `from`, `to`, optional `list` by name
  (default: the first food list).
- The card needs a preview, which `menuToList` does not give today. Split it
  into a pure plan step in domain (what would be added, merged, taken off)
  and the write. Test the plan step first, in `packages/domain`.
- Card: "12 varor till Matlistan: 3 nya, 9 läggs ihop, 1 tas bort". Expand
  to see the lines.
- Meals without a recipe are named on the card ("Tacos har inget recept")
  rather than guessed at.

As built: the card lists the meals that bring ingredients and those with no
recipe; the exact lines are worked out by `menuToList` on Save, not
previewed. Done when: a pasted week menu, then "och handla till det", ends with the
list filled after two Saves, and a second run changes nothing.

## 2. Shopping and things lists

- `list_shopping` (read): lists, and items still needed, per list.
- `add_shopping_items` (change): items by list name, free text through the
  same parser as the add field (`spokenItems`, the ingredient parser), so
  "2 liter mjölk" becomes the same line as when typed.
- Things: the same tool with `for` (a member, resolved by name like
  participants), `size` taken from the size card when not said, `neededBy`.
  "Oliver behöver vinterskor" lands on the things list with his shoe size.
- Ticking items off as bought stays in the list screen: it is done in the
  shop, not in a chat.

## 3. Week letter in the chat

Paste or share a letter from school or preschool; get one card with the
events, actions ("ta med matsäck") and homework it contains.

- This is the one step where the model reads family content that is not
  already in the calendar. The intro text and the store listings' data-safety
  answers must say that pasted letters go to Anthropic.
- The existing readers stay first: `readWeekPlan` (a table) and
  `readHomeworkLetter` (prose) run on the phone, as `WeekMenu.read` does for
  menus. Only what they cannot read goes to the model.
- Output goes to the existing week-letter confirm screen rather than a new
  card: nothing is saved that nobody ticked, one screen for all four routes
  plus this one.
- New tool `propose_from_letter` (change) whose input is the same structure
  the confirm screen takes.

## 4. Actions and homework

- `list_actions`, `list_homework` (read).
- `create_action` (change): one-off actions only, with an owner and a due
  time. Templates (repeating chores) are refused, as repeating events are,
  and sent to the screen that handles them.
- Invariant 6: a one-off action's wakes are planned by `ReminderPlanner` on
  sync; the assistant writes the action through `saveAction` and adds no
  wakes of its own. Deleting is not offered in this step.
- Homework: create and mark done, for one week's object only; never the
  weekly template.

## 5. Streaming replies

`claude_client.dart` sends one request and waits. Switch to server-sent
events, show text as it arrives, and keep the tool loop as is (tool calls
arrive whole at the end of a streamed message). The eight-call cap stays.

## 6. The week at a glance

"Hur ser veckan ut?" with read tools only: conflicts, who drives, days with
no dinner planned, a child's event with nobody responsible (the same rule
the planner warns about). No new tool if `list_events` and `list_meals`
carry enough; check before adding one.

## Not to be given tools, ever

The password vault, positions and places, recovery, trusted devices and
pairing. None of it goes to a third party.
