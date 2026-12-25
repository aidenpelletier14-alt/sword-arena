# SwordArena

A free-for-all Christmas sword fighting game for Roblox. A snowfield under a
glass dome, a safe spawn plaza in the middle, and time — earned out on the
snow — to spend on better swords, or to bank before someone takes it.

Built with [Rojo](https://rojo.space): the Luau lives in `src/` as real files
and syncs into Roblox Studio.

## Getting it running

1. **Get Rojo.** Download `rojo.exe` from
   [the Rojo releases](https://github.com/rojo-rbx/rojo/releases) and drop it
   in this folder, or install the pinned toolchain with `rokit install`.
2. **Install the Studio plugin:** `rojo plugin install`
3. **Start syncing:** `rojo serve`, and leave it running.
4. **In Studio:** File → New → Baseplate, then Plugins → Rojo → Connect, then
   press Play.

Solo works: there are no rounds and no minimum player count.

## How to play

- You spawn on the **plaza**, a red-and-cream checker square in the middle of
  the dome. It is a **safe zone**: nobody can hurt you, you cannot hurt anyone,
  and your time does not tick. Walk out through any of the four candy-cane
  gates and PvP is on. The HUD says SAFE ZONE or PVP ON.
- **Time** is your currency, shown in the gold panel at the top of the screen
  and over your head. You earn 1 for every second you spend alive out on the
  snow.
- **Whoever kills you takes all the time you are carrying.** Leaving the game
  within a few seconds of being hit counts too: the player who hit you gets
  it. The kill feed shows how much changed hands.
- **The bank** is the stone building with columns on the south side of the
  plaza, left of the gate. Walk up to the counter and press **E** to open it:
  deposit some or all of your time to keep it safe, withdraw it to spend it.
  Banked time can't be taken, but it can't be spent either until you withdraw
  it. The bank only works at the counter, so you can't bank mid-fight. Your
  banked time shows under your time at the top of the screen.
- **Progress saves.** Carried time, banked time, kills, the swords you own and
  the one you were holding are all kept between visits.
- **Time zones** appear on the snow as glowing rings with a sign counting down.
  Rolls happen every 15 seconds:
  - **Gold — 2x.** 25% a roll, around the candy canes, up to two at once, a
    minute each. A second gold zone always appears across the map from the
    first.
  - **Red — 3x.** 15% a roll, out among the pines, one at a time, 30 seconds.
  - **Purple — 5x.** 6.5% a roll, anywhere on the open snow, one at a time,
    20 seconds.
- Click to **slash**, double-click for a **heavy strike** — more damage, longer
  cooldown, and it hits where you stand. Both swing straight, like the classic
  Roblox sword: the blade tips out in front of you and back, and the heavy
  strike holds it there a moment. Every swing draws a trail through the air;
  hits throw sparks and flash the target.
- Everyone has a **name tag** with their time and display name. The two
  **leaderboards** on the west side of the plaza rank the server by time and
  by kills.
- **Buy swords** at the pads along the back of the plaza (walk up and hold the
  prompt), or from the **SWORDS** tab on the right edge of the screen. Both go
  through the same server-side check. Purchases are saved. Swords are paid
  for with the time you carry, so withdraw from the bank first if you need to.
- You get 3 seconds of spawn protection, dropped the moment you swing.

### The swords

| Sword | Cost | Slash | Heavy | Cooldown | Look | Effect |
| --- | --- | --- | --- | --- | --- | --- |
| Regular | free | 25 | 50 | 0.50s | The classic: steel blade, gold crescent guard, blue-and-white wrapped grip, gold pommel | — |
| Fire | 500 | 38 | 70 | 0.60s | Crimson all over, twisted guard, flames and embers | Burns the target: 6 damage/sec for 4s |
| Void | 1.5k | 34 | 66 | 0.35s | Black, broad and long, pale cracks across the blade, plain cross guard | Longest reach, heals you for 35% of damage dealt |

Burn refreshes rather than stacks, and a burn kill is credited to whoever lit
the fire.

## How it is put together

```text
src/shared   → ReplicatedStorage/Shared    types, config, remote registry
src/server   → ServerScriptService/Server  authoritative game systems
src/client   → StarterPlayerScripts/Client input, effects, HUD
```

Both entry points use a two-phase bootstrap: every module's `init()` runs
first, then every `start()`. New systems are picked up automatically — drop a
ModuleScript into `src/server/Systems/` or `src/client/Controllers/` that
returns a table with `init` and/or `start`.

| Module | Job |
| --- | --- |
| `server/Systems/ArenaService` | Builds the world — floor, plaza, gates, wall, roof, decorations — and owns the spawn and the safe-zone test |
| `server/Systems/SwordService` | Builds the swords and plaza pads, validates swings, hit detection, damage, effects, purchases, kill credit |
| `server/Systems/TimeService` | Owns both balances, carried and banked: earning, spending, moving to and from the bank, handing a victim's time to their killer, and what a second is worth where you stand |
| `server/Systems/BankService` | Builds the bank on the plaza and handles deposits and withdrawals, checking the player is at the counter |
| `server/Systems/DataService` | Saving and loading: retries, one server at a time per save, autosave every minute, on leaving and at shutdown |
| `server/Systems/ZoneService` | Spawns, counts down and clears the 2x and 3x time zones |
| `server/Systems/AdminService` | Owner chat commands, and who counts as the owner |
| `server/Systems/NametagService` | The time and name tag over every player |
| `server/Systems/LeaderboardService` | The TOP TIME and TOP KILLS boards on the plaza |
| `server/Systems/StatsService` | The player list's Kills, Time and Bank columns |
| `client/Controllers/SwordController` | Mouse input, the swing animation and trail, hit sparks and camera kick |
| `client/Controllers/HudController` | Time and bank balances, zone status, sword shop, kill feed |
| `client/Controllers/BankController` | The bank panel: both balances, an amount box, deposit and withdraw buttons |
| `client/Controllers/OwnerPanelController` | The OWNER tab and its five-tab panel, shown only to the owner |

Only `TimeService` can create, move or destroy time. `SwordService` asks it to
spend and treats a `false` return as "the purchase did not happen";
`BankService` asks it to move time to and from the bank; `DataService` hands
it a loaded save. There is one place to audit the economy.

### Saving

`DataService` keeps one save per player in a DataStore and follows the usual
rules for not losing progress:

- Every load and save is retried, with growing waits between tries.
- Every read-and-write is a single `UpdateAsync`.
- **One server at a time owns a save.** Loading writes the server's id into
  the save as a lock. A server that finds someone else's fresh lock does not
  load, and asks the player to rejoin in a moment. A lock older than three
  minutes belongs to a server that died, and is taken over. This is what stops
  hopping servers from copying time.
- **A save that failed to load is never written over.** In a live game the
  player is asked to rejoin. In Studio they play on with saving off.
- Saves happen every minute (spread out per player), when a player leaves,
  and when the server shuts down (`BindToClose`).

**Testing saving in Studio:** Studio can't reach DataStores until you turn on
**Game Settings → Security → Enable Studio Access to API Services**. Until
then, a yellow note in the top-left corner says saving is off, and nothing is
saved. Studio tests use their own store (`SwordArenaPlayers_Studio_v1`), so
testing in Studio never touches real players' saves.

### Why the client has no authority

The client sends two things: `"Slash"` or `"Lunge"`, and the id of a sword it
wants. It does not send a target, a position, a damage number, or a price.
Sword stats and costs are read from `Config` server-side on every use, swing
damage comes from the tool actually in the player's hand, and the hitbox runs
on the server — a box swept in front of the attacker plus a raycast so swings
don't reach through walls. Time zones are worked out from the player's
position on the server too; there is nothing to claim.

Requests that break the rules are dropped silently rather than punished,
because a laggy player and a cheater look identical from the server's side.

## Owner commands

Typed in chat by the owner — **Nickibadbae23**, set in `Config.ADMIN`.
Anyone else who types one is told no.

| Command | Does |
| --- | --- |
| `/help` | Lists the commands |
| `/give_time <amount>` | Gives you time |
| `/give_others_time <players> <amount>` | Gives other players time |
| `/set_time <players> <amount>` | Sets a balance outright |
| `/kick <player> [reason]` | Removes a player |
| `/ban <player> [reason]` | Bans them for good |
| `/timeout <player> <length> [reason]` | Bans them for a while: `30s`, `10m`, `2h`, `1d` |
| `/unban <username>` | Lifts a ban or timeout |

The owner also gets an **OWNER** tab above the SWORDS tab. It opens a panel
with five tabs along the top, in order:

| Tab | Does |
| --- | --- |
| **Give Time to Me** | Your balance, an amount box with quick amounts (100 to 10M), and one button: GIVE ME 2,500 TIME |
| **Give Time to Everyone** | Players online, an amount, an *Include me* tick box, and one button that says how many it reaches |
| **Ban** | Pick a player, add a reason, press BAN twice. Unban by username sits underneath |
| **Timeout** | Pick a player, pick a length (1m to 1d) or type one, add a reason |
| **Kick** | Pick a player, add a reason |

Each page says in a line what it does, and its button spells out exactly what
will happen. The player picker shows each player's headshot, name, username
and time; owners are listed but cannot be picked. A status bar along the
bottom shows the server's reply with a ✓ or ✕.

The panel is only a convenience: each button sends the server an
`AdminAction`, which runs the same command the owner could have typed — same
owner check, same validation — and rejects anything malformed outright.

`<players>` is a name or display name (the start of one is enough if no one
else matches), several separated by commas (`bob,charlie`), or `me`, `all`,
`others`. Amounts take `k`, `m`, `b`, `t`: `500`, `2.5k`, `1m`.

- **The owner is checked by UserId on the server.** The username is looked up
  once at startup; until then, or if the lookup fails, the name itself is
  matched. To give another account the same powers, add its UserId to
  `OWNER_USER_IDS`. In Studio, commands only work if you are signed in as the
  owner.
- **Bans and timeouts use Roblox's own ban system** (`Players:BanAsync`), so
  they hold across servers and rejoins. That system only works in a published
  game. In Studio the commands fall back to a ban that lasts as long as the
  server, and say so.
- Nobody can kick, ban or time out the owner.

## Tuning it

Nearly everything is in `src/shared/Config.luau`: every sword's damage,
cooldowns, reach, cost, effects and proportions; time per second; how often
zones appear, how long they last, how big they are and what they pay; arena
size, plaza size and roof density; spawn protection; the bank's reach; how
often saves happen.

## The art

Everything is generated in code, so the place is playable before you build
anything, and needs no uploaded assets.

- **One style throughout**: low-poly Christmas in a fixed palette — snow
  white, pine green, deep red, warm gold — set at the top of `ArenaService`.
  Things are grouped on purpose: the presents are piled under the big tree,
  the lights run along the wall.
- **The arena** has a 175-stud radius (350 across), a solid 15-stud ice wall
  with string lights along the top, and a glass roof springing from it. The
  glass is solid, so there is no way out over the top. About 1,800 anchored
  parts in total.
- **The plaza** is an 80-stud square of muted two-tone stone ringed with deep
  red brick and a gold inlay line, behind a stone kerb with snow along it. In
  the middle, the spawn: a three-step marble dais with a gold compass star.
  It is kept deliberately dim — mid-tone stone and marble, no neon and no
  lights right round the spawn. Along the back, a wooden market stall with a
  snowy A-frame roof and fairy lights over the sword pads. A candy-cane gate
  on each side reads SAFE ZONE. The decorated tree sits in one corner with its
  presents, a snowman in the opposite one, the leaderboards on the west side
  and benches on the east.
- **Pines** are faceted cones: each tier is eight WedgeParts round the trunk,
  backs on the axis and fronts on the rim, so they rise to a peak. Tiers
  alternate by half a facet so the edges do not line up, and lumps of snow sit
  on the branch tips. Each wedge sits a hair higher than the last, so no two
  bottom faces share a plane and flicker. Only the trunk is solid.
- **Candy canes** are round, with stripes tilted and turned a little further
  round each time so they read as a spiral, a hook made of short round
  segments with a ball at every joint to hide the seams, and a green bow.
- **Upright posts** are built from explicit axes rather than `CFrame.lookAt`,
  because a perfectly vertical look direction is parallel to lookAt's up
  vector — a degenerate case.
- **Swords** share one builder in `SwordService` and differ only in their
  numbers in `Config` and their guard style (`Crescent`, `Twisted`, `Cross`).
  The blade is a core plate with a WedgePart on each edge for the taper, a
  diamond ridge down the middle, and two mirrored WedgeParts for the point.
  The `Handle` is an invisible core inside the grip. To use a real model,
  replace it all with a `MeshPart` named `Handle`.
- **The swing** moves the sword itself by animating `Tool.Grip` — the
  sword's offset from the hand — which is how the classic Roblox sword did it,
  and in one straight plane, as it did.
  It does not depend on the avatar's joints, so it works on R6, R15 and
  Roblox's newer joint system alike. Your own swing is drawn the moment you
  click, checked against the same cooldowns the server uses; everyone else's
  is drawn when the server announces it. The keyframes are
  `SwordController.SWINGS`.
- **Sounds** use the classic Roblox sword asset IDs in `Config.ASSETS`. All
  optional — if one fails to load the game still plays.

Set `ARENA.GENERATE_PLACEHOLDER = false` to use your own map: a model named
`Arena` with its own `SpawnLocation`.

## Checks

```bash
stylua src
```

```bash
selene src
```

CI runs both on every push and pull request.

A smoke test actually **executes** the game's code against a Rojo-built place,
using [Lune](https://lune-org.github.io/docs) to stand in for Roblox. Lune
checks every property name and enum value against the real Roblox API, so it
catches the runtime errors a type-checker cannot:

```bash
rojo build default.project.json -o smoke.rbxl
```

```bash
lune run tools/smoke.luau smoke.rbxl
```

```bash
lune run tools/smoke.luau smoke.rbxl client
```

```bash
lune run tools/smoke.luau smoke.rbxl boot
```

- **server** starts from a workspace like a fresh *File → New → Baseplate*
  place and runs every system. It checks the default baseplate and spawn are
  gone, Terrain is untouched, the arena and pads exist, and the spawn pad is
  solid and flush with the plaza. It checks each zone kind appears in its band,
  lasts its time and respects its cap; that two gold zones land at least 135°
  apart, over 50 trials; and that time is 0 on the plaza, 1 on open snow and 3
  in a red zone. It sends the server a slash and a heavy strike in the same
  instant and checks only one counts. It runs every owner command as the owner
  and as a stranger,
  builds a name tag and the leaderboards, gives a stand-in player a sword and
  checks its trail, measures which way each guard bends, checks no cone wedge
  shares a bottom plane with another, checks every post is truly upright, and
  scans every part in the arena for a NaN transform. It checks there are no
  lamps, no fairy lights and no neon right round the spawn. It drives the
  owner panel's server side as the owner, as a stranger and with malformed
  input. Then the bank: it checks the building has its counter, prompt, vault
  and sign and that nothing else on the plaza stands inside it; deposits,
  withdraws and "all"; sends junk amounts and actions; and tries to bank from
  the dais, the open snow, while dead and while loading. It lands a real
  killing slash and checks the killer gets every carried second and the bank
  is untouched, and that leaving mid-fight hands your time over. Then saving,
  against an in-memory DataStore: a player leaves and rejoins and gets back
  their time, bank, kills and swords; a Studio save that won't load is never
  written over; and with two stand-in live servers, only one can load a save
  at a time, a dead server's lock is taken over, the old server can't write
  over the new one, a failed load asks the player to rejoin, and shutdown
  saves everyone and releases their saves.
- **client** builds the whole HUD, opens and closes the shop, and starts the
  sword controller. It then puts a sword in a stand-in player's hand, wires
  it up twice the way the Backpack and the character both do, clicks it, and
  checks exactly one swing reaches the server; that a quick second click is a
  heavy strike; that the click moves the sword; and that every swing stays in
  one straight plane and points the blade straight out. Then it opens the
  owner panel and works through it: the five tabs are there and in order,
  each shows only its page, every page's button says the right thing and
  sends the right action, BAN needs a player and two presses and refuses an
  owner, and the status bar shows the server's reply. Last, the bank panel:
  amounts like 2,500, 2.5k and 1m parse and junk doesn't, it opens on the
  server's word with both balances, every button sends exactly what it says,
  the status line shows the server's answer, dying closes it, and the kill
  feed shows the time that changed hands.
- **boot** runs the real `init.server.luau`, with broken leftover modules
  planted in the place, and checks they are cleaned up and nothing is
  reported as an error.

What it cannot do is render anything: it proves the models are built as
intended, not that they look right.

## Known rough edges

- Renaming `SAVE.STORE_NAME` in Config starts everyone from zero. Don't
  change it once players have progress.
- Spawn protection is a plain ForceField, so a player who never swings is
  invulnerable until they do. The plaza is separate and always safe.
- Each module is required in its own `pcall`, so one broken module cannot take
  down the rest. In Studio, **any startup failure — server or client — is
  printed in red in the top-left corner of the screen**. If the game ever looks
  half-built, or something does nothing when it should, that text is the first
  thing to read.
- No two swings are accepted closer together than `MIN_SWING_GAP` (0.1s). The
  slash and heavy cooldowns are separate, so without it a slash and a heavy
  strike sent in the same instant would both land.
- Modules from older versions that Rojo left in the place (`RoundService`,
  `WingService`) are deleted at startup instead of failing.
- The podium swords are static. Spinning them would mean replicating a CFrame
  every frame from the server; a client controller could do it for free.
