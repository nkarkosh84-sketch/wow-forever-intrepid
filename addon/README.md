# In-game addon work

This folder holds the guild's in-game addons for **WoW: Forever** (Lua 5.1, interface 16001). They are not part of the web build: `npm run build` and `npm run lint` do not touch this folder; the CI job "Addon lint and tests" checks it. The plan and the measured facts are in `docs/design/loot-addon.md`. The strings the addon and the Raid Desk exchange are defined in `docs/spec/exchange-v0.md`, and `docs/design/award-import.md` wins wherever the two differ.

| Path | What |
| --- | --- |
| `IntrepidManager/` | **Intrepid Manager**, the loot addon, build 0.0.50 (TOC, entry point, `Bindings.xml` the key binding, `core/` pure logic, `game/` the loot window, the bags, the trade and the council session, `net/` messages between players, `ui/` windows) |
| `IntrepidProbe/` | **IntrepidProbe** 0.6.3, a developer tool that records what the client offers. Not for players. See `IntrepidProbe/README.md`. |
| `tests/` | Lua 5.1 tests, their stand-ins for the game, and the window storyboards |
| `tools/` | Python tools: the exchange-string fixtures, invented test data, the API-name list and its check. See `tools/README.md`. |

## Intrepid Manager

The app holds the roster, the priority lists and the permanent record; the addon runs the loot council in the game and carries the result back as a pasted string.

**Open it:** type `/im` (it opens or closes the window; `/im show` only opens it), click the round button on the edge of the minimap, or set a key in Game Menu, Key Bindings, Intrepid Manager. One window opens with a tab for each part, along the bottom: **Loot session** (the loot master's session window), **History** (the loot history), **Priorities** (the guild's loot priorities, read only; below), **Raid Desk** (import a night, export the awards, the drop list), **Group** (who has which version of the addon, who has the council's rank) and **Settings** (the minimap button, a key, the version). Loot session and Raid Desk show only for the guild rank Officer Alt and higher (or a player with a session of their own); a raider's window has History, Priorities, Group and Settings, and `/im help` lists only a raider's commands (the others still work when typed). **Answer window** and **Voting window** (bottom right) bring those two windows back; during a session they open by themselves. `/im help` lists the typed commands; the test tools (`/im selftest`, `facts`, `inspect`, `msgtest`, `loot`, `window`, `dj`) are typed commands only.

**Priorities** shows, read only, the guild's loot priorities from the copy the addon has (to everyone with the addon: one setting, `PriorityView.AUDIENCE`, decides who sees it): a loot master imports the Raid Desk's Copy for addon, and the priority sync passes the copy to every guildmate's addon. At the top, **Zone** picks All zones, one zone (A to Z by its name: the one the copy gives it; else the zone its priorities' bosses name, as the Raid Desk writes a boss "Hollow Test Barrow · Grimtooth the Test Boss" (the name most of them give, the first A to Z on a tie); else "Zone 991") or No zone; **Collapse all** closes every boss shown and **Expand all** opens every heading; **Hide completed & unassigned** hides an item nobody is listed for and one whose list is complete (every player received it, every note finished), as the Raid Desk's toolbar does; **Only mine** keeps the items you are on and have not received. With All zones each zone is a heading with its bosses under it; with one zone, its bosses. A boss under its zone does not say the zone again ("GRIMTOOTH THE TEST BOSS" under Hollow Test Barrow); under No zone, or when it names another zone, it shows its whole text. A click on a heading closes or opens it (+ is closed), and each heading counts the items it shows. Each item has its icon (a question mark for one typed without an item id) and shows the game's tooltip when hovered; your own are in green. A click on an item shows on the right its council note and its list, numbered as the Raid Desk numbers it, each line with its tag as the Raid Desk labels it: RECEIVED, DONE for a finished note, and TOP PICK (the first line) or NEXT UP for the next one, in gold with its number. The addon adds to RECEIVED the date the copy gives ("RECEIVED Nov 28", the year only when it is not this one; none when the copy gives none); the Raid Desk's list shows RECEIVED without a date. The zone, the closed headings and both boxes are kept in the saved variables; while Only mine is on every heading starts open, and what you close then lasts until you clear it. The tab counts what the copy says was received: an item awarded in the addon tonight shows as received after the next Copy for addon.

- **Built:** import the night from the Raid Desk ("Copy for addon"), a council session (items offered, raiders answer within a countdown, with a note per item; the loot master sees who has not answered and how many responses are logged; outside a group, a session for the loot master alone, a practice (its awards are shown in the History as Practice and never exported) or logged; Start says what the awards are filed under, and asks first with an old night or none: the night's raid, or Custom, a name of the loot master's that starts as the date and goes on each award; Quick Session Mode keeps that answer for the Starts that follow until the next login or Reset in Settings), a session that survives a `/reload`, a disconnect or a logout (the loot master's whole session comes back with its countdown, answers, votes, awards and hand-out list, and its open offers go to the group again; a raider's open offers, answers and voting window come back; a raider who joins late or comes back gets the open offers by whisper; a game crash still loses what happened since the last `/reload`, logout or exit), award then trade (several items per trade, only what was won), a version check, council voting (the guild rank Officer Alt and higher plus the loot master; everyone sees the votes in a voting window, the council votes, the loot master awards), rolls when Decided by is Roll (once the answers close, 1 to 100 for every answer but Pass, shown to everyone with the addon and kept on the award in the History, never exported), the awards log and its export, a loot history of every award made on this account and every award announced in the sessions this account was in (searchable by player, item, dungeon or raid, and date; Export takes only the awards made; a right click on an award changes the winner or Decided by, takes an award back, or logs or deletes a practice; a right click on a night or raid renames it or deletes it, after "delete this session" is typed), a loot test and a message test. When the player has the community addon DungeonJournal (an optional dependency, read only), the session window says where an item drops and `/im dj` checks what the journal holds. Inside dungeons and raids the **drop log** counts which creature dropped which items (never who looted them), and `/im drops` turns it into a drops string for the Raid Desk's drop list import (live since 2026-11-29; `docs/design/drop-list-import.md`); with DungeonJournal, the loot master ticks whole dungeons from the journal into the same string.
- **Not built yet:** priorities and marks in the council windows, autopass, settings beyond the minimap button, a debug log. (The council rank is fixed in the addon, never a setting.)
- **Checked in the game:** the self-test passes on the live client (2026-11-12, Windows, build 70888). The import window read a night copied from the live Raid Desk, and the main window opened (2026-11-15, build 0.0.29). Award then trade, the version window, the export window with a real paste and a session with two players have not run yet; nor have the minimap button and the key binding.

### Install (testers)

1. Copy the `IntrepidManager` folder into the live game's addons folder: the `_forever_` folder of the World of Warcraft install, then `Interface/AddOns/` (create it if it is missing).
2. Restart the game. On the character screen open **AddOns** and make sure **Intrepid Manager** is ticked.
3. In the game, `/im` opens the window, `/im help` lists the commands and `/im version` shows the build. A new build needs only `/reload`, unless it adds a file: then restart the game.

The game writes `WTF/Account/<account>/SavedVariables/IntrepidManager.lua` at `/reload`, logout or exit. **It contains character and guild names. Never commit it or paste it into an issue.** Report the facts instead.

## Develop

- **The client's Lua is 5.1**, without `io`, `os`, `require` or `debug`. No `goto`, no integer division, no bitwise operators. Interface number `16001`. Never set `AllowLoadGameType: classic` in a TOC: the client then hides the addon or loads it as a Classic addon.
- **Pure logic in `core/`, with tests.** Everything that does not need the game (priority order, name matching, strings) is a plain module; client calls sit in a thin layer on top.
- **Run the checks from this folder** (`cd addon`):

  ```
  lua5.1 tests/run.lua
  luacheck IntrepidManager tests
  lua5.1 tests/storyboards.lua                # draws the windows into build/pictures
  python3 -B tools/api_lint.py check
  python3 -B tools/exchange_fixtures.py check
  python3 -B tools/synthetic.py selftest
  ```

  The tests read the shared fixtures in `../docs/spec/fixtures/` (the `SPEC` path in `tests/run.lua`).
- **Lua 5.1 on a Mac.** Homebrew has no Lua 5.1 package. Build a private copy with [hererocks](https://github.com/luarocks/hererocks) (nothing is installed system-wide; deleting the folder removes it):

  ```
  python3 -m venv ~/.local/hererocks-venv
  ~/.local/hererocks-venv/bin/pip install hererocks
  ~/.local/hererocks-venv/bin/hererocks ~/.local/lua51 -l 5.1 -r latest
  ~/.local/lua51/bin/luarocks install luacheck
  export PATH="$HOME/.local/lua51/bin:$PATH"   # then lua tests/run.lua and luacheck IntrepidManager tests
  ```

  CI runs Linux Lua 5.1, which differs from the Mac in small ways (`tostring(0/0)` is `-nan` there): never assert on a printed NaN.
- **Client names need evidence.** Every name the client provides (a function, a namespace member, an event, a template, a font) needs an entry in `tools/api-known.json` naming its evidence, or an `unverified` entry that says why and what to test. Add a client global to `read_globals` in `.luacheckrc` too. The window tests use the strict stand-ins in `tests/support/strict_ui.lua`, which refuse any name that is not on the list.
- **Windows** live in `IntrepidManager/ui/`: they read a view-model and call the callbacks they are given, and never touch the loot API. Build them with `ui/Kit` and give each one a storyboard in `tests/storyboards/`; CI keeps the pictures as the `window-pictures` artifact.
- **In the game,** test with two clients when you change messaging, master loot or trading, and say in the pull request what you tried. The pattern is always: a person runs a test, the addon writes its file, someone reads the file afterwards. There is no live, automated probing of the game.

## License

MIT, like the repository. The code is our own. Do not copy code from RCLootCouncil (GPL-3.0), Gargul (All Rights Reserved) or DungeonJournal (All Rights Reserved), nor DungeonJournal's data; reading how they work to understand an idea is fine. Embedded libraries keep their own licenses.
