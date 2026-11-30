# Changelog

## 0.16.0
- **New version notice**: players with GrupoFacil tell each other, silently (addon message to the group, the guild, or a whisper to players you already talk to through the addon; never a chat channel), which version they have. When someone has a newer one, one line in the chat says so, once per session, with where to update. The newest version seen is remembered and the line comes back once per session until you update.
- `/gf version` shows your version and the newest one seen; the minimap button's tooltip shows it too. Turn the notice off in the options (General).
- Test versions never announce themselves to players with a published version, and a version far above yours is ignored. Nothing is sent while the game restricts chat.

## 0.15.0
- **List group** in the Dungeons tab (next to **Search again**) lists your group in Looking For Group, in Dungeons, without opening the game's window. Pick up to 3 dungeons (the game's limit); the ones for your level come first, and **All dungeons** shows the rest. The dungeons of the Dungeon filter start picked. Same fields as the game's own List button, and no description (the game keeps that box for the player).
- Once the game confirms the listing, the list switches to **Players** and **Search again** becomes **Search players**, glowing: one more click searches who is looking for a group in the dungeons you listed (the game allows one search or listing per click).
- Listed, the button becomes **Remove listing**. Only the leader (or a solo player) can list or remove.
- **Ask to join** (Dungeons) and **Join** (Quests) also work when you are in a group: the leader asks for the whole group, and only when the group has room for all of you. The game's Looking For Group has no way to apply with your group and can't invite someone who is already in a group, so:
  - If the other leader uses GrupoFacil, the request (with who comes along) shows in their Quests tab. When they click **Invite**, everyone in your group who has GrupoFacil leaves your group by themselves and their invite is accepted on its own. Whoever has no GrupoFacil gets the invite once they are out of the group.
  - If the other leader doesn't use GrupoFacil, the whisper says who comes along. When the leader whispers back, GrupoFacil offers to leave your group (one click; your group's GrupoFacil players leave with you) and the leader's invite is accepted on its own.
  - The rest of your group is told, in the chat, that you asked for everyone.

## 0.14.1
- The ready message of **Recommend to a friend** is shorter and no longer counts clicks.

## 0.14.0
- **Groups for your quests**: a magnifier next to every quest in the objective list (under the minimap) and in the quest details of the quest log. Click it and GrupoFacil searches Looking For Group (Quests & Zones, the quest's zone; a dungeon quest searches the dungeon) and opens the new **Quests** tab.
- The Quests tab lists the zone's groups and players: groups doing that quest first, then groups where someone has it, then the rest of the zone. **Join** asks the leader; **Invite** asks a solo player in.
- Players who also use GrupoFacil tell each other, silently (addon whisper, never a chat channel), which quests they are on. The leader gets your request in the Quests tab and invites with one click.
- **Create group** lists you in Looking For Group for the quest's zone with the same fields as the game's own List button (playstyle: fun and relaxed, which the game requires). Whoever clicks the magnifier on the same quest finds you first, because GrupoFacil players tell each other their quest. A dungeon quest lists a normal dungeon group for that dungeon. If the game refuses or doesn't answer, the addon says so, and keeps the game's error in `/gf diag`. **Remove listing** takes it out.
- Options in the Quests tab: auto-invite players who ask for the same quest (off by default, at most 6 invites every 10 minutes), auto-accept the invite from the leader you asked (on, for 2 minutes after asking), and show or hide the magnifier.
- When the quest is done, the addon offers to leave the group and to remove the listing. It never does either on its own.
- A warning when you get close to the game's limit of about 16 groups joined per hour.
- **Dungeons** and **Quests** are tabs of the same window (in the title bar). `/gf quests` and the magnifier open the Quests tab; opening with Looking For Group always shows Dungeons. A join request that arrives while you are on Dungeons shows as a count on the Quests tab.
- The Quests tab shows the quest's objective, and players who use GrupoFacil see the name, objective and place of the quest your group is listed for (the game doesn't let addons write the listing description).
- The **Find group** button in the quest details and the magnifier in the objective list move out of the way of other addons' buttons (for example Spoken's Play); with no free spot they hide instead of covering anything.
- **What's New** has one page per version, and the first page always has its own box to report bugs, feedback and ideas to the author.
- Nothing is sent while the game restricts chat (instances, encounters). Search, create and remove only run from your click, one per click.
- `/gf debug demo` fills the Quests tab with fake players to try it alone (nothing is sent; `/gf debug demo off` leaves). `/gf debug ping [name]` checks that silent addon messages reach a player.
- After a quest search, the Dungeons tab searches dungeons again (Search again, or switching back to the tab), even when the game's window stays on Quests & Zones.

## 0.13.0
- **Report a problem**: a window to send bugs, wrong texts and ideas straight to the author (note icon in the title bar, the options, or `/gf bug`). Reports wait on your computer and go out by themselves when the author is online; you see the state of each one and get a message when it is received and when it is marked.
- `/gf bug <text>` reports from the chat; `/gf bug list` lists your reports.
- Players on another ruleset (PvP, RP...), and possibly on the other faction, can't reach the author through the game. The report window always shows a link to the comments on CurseForge, and when your reports never reach the author for days it says so in the window and once per session in the chat. `/gf bug link` prints the link.
- Reports work with Forever names (name and surname).
- The report window fits its texts in every language: long labels wrap and push the rest down, report types move to a second line when they don't fit, and your reports keep a piece of what you wrote after they are delivered.
- The note icon in the title bar glows until you open the report window for the first time.
- **What's New**: a window with the changes of the version opens every time the addon loads until you tick "I've read it" at the end of the list. It comes back with the next version. `/gf news` or the options open it any time.
- The list now uses the whole window height the first time it opens.
- `/gf spec` with no talent points says so instead of showing the class name.
- A group member the game fails to describe, or a native search that never answers, no longer logs an error in `/gf diag`.

## 0.12.0
- **Who is this? (/who)** in the right-click menu: opens the chat with `/who "Name Surname"` typed in; press Enter (the game only allows /who from your own chat). The answer shows in the row's tooltip: the player's guild (the Looking For Group data has none) and their exact zone, kept for 30 minutes.
- The dungeon list counts only what the list would show with your current filters.

## 0.11.0
- **Friends and guild first**: your friends (including Battle.net friends playing Forever) and guild members get an icon next to their name and go to the top of the list.
- Players on your game ignore list no longer show up.
- **Right-click a row** to hide it for this session or to block the player. Blocked players stay hidden after a reload.
- **Hidden (N)** button next to Search again: lists everyone you hid or blocked, with **Show** / **Unblock** for each one and **Show all**.
- Unblocking also works in the options (**Unblock all**) or with `/gf unblock <name>` / `/gf unblock all`; `/gf blocked` lists them.

## 0.10.0
- **Needs you**: groups with an open spot for a role you marked in Looking For Group get a green bar and a "needs you" tag.
- The Needs filter uses the open spots the game reports for each group (tank, healer, DPS) instead of guessing from the members.
- Each role filter shows how many results fit it.
- **Dungeon filter**: pick one or more dungeons from the ones in the current results, each with its suggested level.
- **Group tooltip**: every member's role, class and level, the open spots, the leader's zone and the dungeon's level range. A solo player's tooltip shows their zone.
- **Compact mode**: Hide filters folds the filter rows so more of the list fits. The filters keep working and the status line tells you they are on.
- New message variables: `{role}` (your roles in Looking For Group) and `{activity}` (the group's dungeon).

## 0.9.1
- Now also published on Wago Addons (addons.wago.io/addons/grupofacil), so WowUp and the Wago app can install and update it.

## 0.9.0
- New languages: Spanish (Spain), Spanish (Latin America), German and French. The language now follows your game client until you pick one; the options have a language list.
- The window can be resized: drag the corner. More rows fit in a taller window and long names or activities are no longer cut short as soon.
- Role icons instead of T/H/D letters in the list, the tooltips and the role filters.
- Changing the language now asks you to reload with a **Reload now** button, because the game can block add-ons from reloading the interface on their own.

## 0.8.1
- Options: the version line no longer overlaps the language selector.

## 0.8.0
- Quick tour for new users: the first time the window opens, a banner offers a 30-second tour that points at each part of the window (modes, filters, row buttons, Search again, message and options). It never starts on its own.
- One-time chat tip after installing: open Looking For Group or type `/gf`.
- `/gf tour` (or the **Show the tour** button in the options) shows the tour again.

## 0.7.0
- Options button opens the options in the add-on's own window (same content as *Options > AddOns > GrupoFacil*, kept in sync).
- Author credit in the main window and in both options screens.

## 0.6.0
- Minimap button: left-click opens the window, right-click opens the options, drag to move. Can be hidden.

## 0.5.0
- English interface by default, with Brazilian Portuguese available. Switching the language reloads the UI.

## 0.4.1
- Search again waits after any search and explains when the game throttles back-to-back searches.
- The class name sent by the server is no longer shown as a spec.

## 0.4.0
- Options page in *Options > AddOns* and an entry in the AddOns menu.

## 0.3.0
- Join request message in English by default, and customizable.

## 0.2.0
- Built-in diagnostics (`/gf diag`).

## 0.1.0
- First version: level, class and role filters for the Looking For Group list; Invite, Ask to join and Whisper.
