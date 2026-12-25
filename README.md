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
- **When you die, you lose all the time you are carrying.** Whoever killed you
  takes it; if nobody did (a reset, say), it is simply gone. The kill feed
  shows how much changed hands. **Leaving the game keeps it**: your carried
  and banked time are saved and waiting when you come back.
- **The bank** opens from the **BANK** tab on the right edge, wherever you
  are: deposit some or all of your time to keep it safe, withdraw it to spend
  it. Banked time can't be taken, but it can't be spent either until you
  withdraw it. One rule: no deposits for 10 seconds after you are hit, so a
  fight you are losing can't be escaped by banking.
- **The parkour world** is through a doorway in the ice wall at the far end
  of the dome, straight across from the sword stall. Outside, a **giant
  Christmas tree** rises out of the clouds, and the course winds once round
  it: wrapped presents with bows, peppermint discs, blocks of ice hung with
  icicles, flat candy-cane planks, gingerbread bridges and dark stone pads,
  24 pieces up to a round platform 34 studs up, ringed with candy-cane posts
  and lights under a great gold star. On top is a **20x time zone that never
  ends**; it pays only up there.
  - **Easy, one by one.** The pieces are at least 4 studs across (the
    planks 2.6), every jump is at most about 4 studs and every step up at
    most 2, all well inside a normal Roblox jump. No piece can be skipped:
    from any piece only the next is in reach (even a perfect jump, feet
    stretched over both edges, falls two studs short of the one after), and
    the next lap is always far overhead.
  - **Kill blocks** are red and impossible to miss: a glowing red core that
    throbs inside a shimmering red energy shell, bristling with red spikes,
    lit red, throwing sparks, with a red skull floating over each. A low red
    bar, wider than the bridge and with black-and-yellow posts at its ends,
    guards the near end of each bridge, so the only way on is over it (you
    jump onto each bridge from level, so any normal jump clears it); a
    spiked red pool covers the near half of each stone pad, so you have to
    land past it. The spikes are exactly as tall as the kill zone. Touch one
    and you die; a sign on a post beside the doorway, out of the way, warns:
    RED BLOCKS KILL.
  - **Falling kills you**: there is nothing under the course but cloud, and
    the tree and the clouds are scenery you fall through. Like any death,
    you lose the time you carry.
- **SAFE ZONE / PVP ON** switches the instant you cross the plaza's edge.
- **Time orbs** float over the snow now and then, up to four at once. Every
  15 seconds there is a roll: **white** (10 to 50) comes 18.5% of rolls,
  **green** (60 to 490) 14.9%, **purple** (500) 9.5% and **black** (600 to
  1,500) 2.1%. The amount floats above each orb. Walk into one to take it.
- **Progress saves.** Carried time, banked time, kills, the swords you own and
  the one you were holding are all kept between visits.
- **Time zones** appear on the snow, each laid out like a clock dial: a thin
  ring with a fine bezel outside it, hour ticks round the inside, a circle of
  dashes turning, a hand sweeping round a hub in the middle, a soft tint, and
  a sign counting down. The black hole adds a second orbit and a shimmering
  field round its core; the rainbow's dial shimmers through the colours. Rolls happen every
  15 seconds:
  - **Gold — 2x.** 25% a roll, around the candy canes, up to two at once, a
    minute each. A second gold zone always appears across the map from the
    first.
  - **Red — 3x.** 15% a roll, out among the pines, one at a time, 30 seconds.
  - **Purple — 5x.** 6.5% a roll, anywhere on the open snow, one at a time,
    20 seconds.
  - **Black — 10x.** 2% a roll, anywhere on the open snow, one at a time,
    15 seconds. Pitch black.
  - **Black Hole — 100x** and **Rainbow — 1500x** never appear by themselves:
    only the owner can spawn them, from the owner panel's Ring Spawn tab. The
    black hole is a black floor with rings swirling both ways round a dark
    sphere; the rainbow zone shimmers through the colours under a beam of
    light. 30 and 20 seconds.
- Click to **slash**, double-click for a **heavy strike** — more damage, longer
  cooldown, and it hits where you stand. Both swing straight, like the classic
  Roblox sword: the blade tips out in front of you and back, and the heavy
  strike holds it there a moment. Everyone sees everyone's swings. Every
  swing draws a trail through the air; hits throw sparks and flash the target.
- Everyone has a **name tag** with their time and display name. The two
  **leaderboards** on the west side of the plaza rank the server by time and
  by kills.
- **Buy swords** at the pads along the back of the plaza (walk up and hold the
  prompt), or from the **SWORDS** tab on the right edge of the screen. Both go
  through the same server-side check. Purchases are saved. Swords are paid
  for with the time you carry, so withdraw from the bank first if you need to.
- You get 3 seconds of spawn protection, dropped the moment you swing.
- The **SETTINGS** tab, under SWORDS, has three sections down a sidebar,
  with sliders you can drag or step and animated switches, and a reset
  button:
  - **Gameplay**: the **auto clicker** (it does what a double-click does -- a
    click, then a second click straight after, one full heavy swing -- each
    time your sword is ready, and never spams), outlines round other
    players' hitboxes, and sound effects volume.
  - **Graphics**: field of view (up to 120), brightness, shadows, and visual
    effects (snowfall, trails, sparkles and flames; swings always show).
  - **Interface**: an FPS and ping counter, and the kill feed and name tags
    on or off.
  All of it changes only your own screen. Settings last for the visit.
- **Phones and tablets** are supported. Tap to slash and double-tap for a
  heavy strike. On a touch screen the tabs are bigger and spaced out, the
  shop is wider, the kill feed moves to the top-left (out from under the
  thumbstick), the owner's ability buttons size themselves for thumbs, and
  every panel shrinks to fit the screen.
- Down the right edge, top to bottom: **OWNER** (owner only), **BANK**,
  **SWORDS**, **SETTINGS**. Opening one panel closes the others, and the tabs
  hide while a panel is open.

### The swords

Every sword but the owner's hits the same: **a slash takes half your health,
so two kill, and a double tap (heavy strike) kills outright** — 50 and 100
damage, 0.5s and 1.1s cooldowns. A dearer sword is a look, not an edge;
Galaxy and Time reach a little further, without a longer blade. The Owner
Sword kills in one hit.

| Sword | Cost | Reach | Look |
| --- | --- | --- | --- |
| Regular | free | standard | The classic: steel blade, gold crescent guard, blue-and-white wrapped grip, gold pommel |
| Fire | 500 | standard | Crimson, a glowing heated ridge, small flames and embers, twisted guard |
| Void | 1.5k | standard | Black, broad and long, pale cracks across the blade, plain cross guard |
| Galaxy | 3k | +1 stud | Deep indigo with tiny stars on both faces, a violet glowing ridge, a silver crescent guard with a cyan gem |
| Time | 5.5k | +1.5 studs | Polished brass with clock ticks down the blade, a clock face for a guard, gears on the quillons |
| Owner | owner only | standard | Pearl blade with glowing gold edges, golden wings, a ruby at the heart, and the OWNER tag floating over the tip, drawn on top of everything so everyone can see it. Has abilities (below) |

### Owner Sword abilities

Six abilities, and they are meant to be overpowered. While the owner holds
the Owner Sword, their buttons sit on the **left side of the screen** (tap
them on a phone), and on a keyboard each has a key. The server checks the
owner, the sword and the cooldown every time. Nobody on the spawn plaza or
under spawn protection is ever touched, and every kill is the owner's.

| Key | Ability | Cooldown | What it does |
| --- | --- | --- | --- |
| Z | 🌟 Judgement | 15s | Pillars of light strike every enemy within 60 studs. Instant kill |
| X | 🌀 Black Hole | 12s | A black hole 25 studs ahead drags everyone within 30 studs in for 3 seconds, then crushes anyone at its heart |
| C | ⏱️ Time Stop | 20s | Every enemy on the map freezes for 5 seconds, and the world goes grey |
| V | 🔥 Inferno | 8s | A wall of fire 40 studs long burns everything in front of you. Instant kill |
| B | 🗡️ Assassinate | 4s | Teleport behind the nearest enemy within 80 studs and kill them |
| N | 👑 Ascension | 25s | Full health, untouchable and twice as fast for 10 seconds |

The shop shows a 3D picture of each real sword, built from the same models.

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
| `server/Systems/BankService` | Deposits and withdrawals from the BANK tab, refusing deposits straight after a hit |
| `server/Systems/OrbService` | Spawns time orbs on the snow and pays out the one you walk into |
| `server/Systems/ParkourService` | Builds the parkour past the far wall, its lava and the 20x zone on top |
| `server/Systems/AbilityService` | The Owner Sword's six abilities: checks the owner, the sword and cooldowns, then does the damage, pulling, freezing and teleporting |
| `server/Systems/DataService` | Saving and loading: retries, one server at a time per save, autosave every minute, on leaving and at shutdown |
| `server/Systems/ZoneService` | Spawns, counts down and clears the 2x and 3x time zones |
| `server/Systems/AdminService` | Owner chat commands, and who counts as the owner |
| `server/Systems/NametagService` | The time and name tag over every player |
| `server/Systems/LeaderboardService` | The TOP TIME and TOP KILLS boards on the plaza |
| `server/Systems/StatsService` | The player list's Kills, Time and Bank columns |
| `client/Controllers/SwordController` | Mouse input, the swing animation and trail, hit sparks and camera kick |
| `client/Controllers/HudController` | Time and bank balances, zone status, sword shop, kill feed |
| `client/Controllers/BankController` | The BANK tab and its panel: both balances, an amount box, deposit and withdraw buttons |
| `client/Controllers/SettingsController` | The SETTINGS tab: gameplay (auto clicker, hitboxes, volume), graphics (field of view, brightness, shadows, effects) and interface (FPS counter, kill feed, name tags) |
| `client/Controllers/WorldController` | Spins the zone rings, bobs the orbs, switches visual effects, draws hitbox outlines |
| `client/Controllers/AbilityController` | The owner's ability buttons on the left, their keys and cooldowns, and every ability's effect |
| `client/Controllers/OwnerPanelController` | The OWNER tab and its six-tab panel, shown only to the owner |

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
| `/spawn_ring <kind>` | Spawns a time zone somewhere on the snow: Gold, Red, Purple, Black, BlackHole or Rainbow. Everyone is told you spawned it |

The owner also gets an **OWNER** tab at the top of the right edge. It opens a panel
with six tabs along the top, in order:

| Tab | Does |
| --- | --- |
| **Give Time to Me** | Your balance, an amount box with quick amounts (100 to 10M), and one button: GIVE ME 2,500 TIME |
| **Give Time to Everyone** | Players online, an amount, an *Include me* tick box, and one button that says how many it reaches |
| **Ban** | Pick a player, add a reason, press BAN twice. Unban by username sits underneath |
| **Timeout** | Pick a player, pick a length (1m to 1d) or type one, add a reason |
| **Kick** | Pick a player, add a reason |
| **Ring Spawn** | A button for every ring, 2X up to the 100X black hole and the 1500X rainbow. Press one and it appears somewhere on the snow, and the whole server is told you spawned it |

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
  A red-and-gold mosaic ring is laid into the floor round it, and red
  carpet runners lead from it to the sword stall and to the gate on the
  parkour's side. It is kept deliberately dim — mid-tone stone and marble, no
  neon and no lights right round the spawn. Along the back, a wooden market
  stall, with a snowy planter and small pine in each corner beside it, a
  snowy A-frame roof and fairy lights over the sword pads. A candy-cane gate
  on each side reads SAFE ZONE. The decorated tree sits in one corner with its
  presents, which glow softly in their own colours and twinkle now and then,
  a snowman in the opposite one, the leaderboards on the west side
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
  Each has a collar where the blade meets the guard, metal rings at both
  ends of the grip and a gem in the pommel; most have a bright bevel line
  just inside both edges, into the point. Fire has molten veins down its
  faces, Void glowing purple edges, Galaxy soft clouds of colour among its
  stars, and Time a mark for every hour on its clock. Swings leave a
  two-tone trail, white-hot first.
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
  checks its trail, measures which way each guard bends, checks that no two
  faces in a tree lie on top of each other (the cause of trees flickering as
  you moved; the old trees had 252 such pairs), checks every post is truly
  upright, and
  scans every part in the arena for a NaN transform. It checks there are no
  lamps, no fairy lights and no neon right round the spawn. It drives the
  owner panel's server side as the owner, as a stranger and with malformed
  input. Then the swords: every one hits the same and only Galaxy and Time
  reach further; five pads fit under the stall and the Owner sword has none;
  Galaxy has its stars, Time its clock, Fire small flames and no fire blob;
  there is a 3D model of each for the shop; and only the owner can hold the
  Owner sword, which wears the OWNER tag. Then the zones: the 10x black zone,
  and every zone with one thin ring, a soft tint, circling dashes and no big
  glow. Then the orbs: white up to 50, purple always 500, black 600 to 1,500,
  values in tens, cheap colours commonest, colours follow value, and walking into one pays once while touching it from
  far away pays nothing. Then the snow: snow caps on every tree tier, no blobs
  left, and real terrain drifts. Then the bank: deposits, withdraws and "all"
  from anywhere; junk amounts and actions; refusals while loading and for 10
  seconds after a hit. It lands a real killing slash and checks the killer
  gets every carried second and the bank is untouched, that a death with no
  killer still loses the time, and that leaving mid-fight keeps your time and
  saves it. Then saving,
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
  owner panel and works through it: the six tabs are there and in order,
  each shows only its page, every page's button says the right thing and
  sends the right action, BAN needs a player and two presses and refuses an
  owner, and the status bar shows the server's reply. Then the bank panel:
  amounts like 2,500, 2.5k and 1m parse and junk doesn't, the BANK tab opens
  it with both balances, every button sends exactly what it says,
  the status line shows the server's answer, dying closes it, and the kill
  feed shows the time that changed hands. Last, settings and the world: the
  tabs run OWNER, BANK, SWORDS, SETTINGS and only one panel opens at a time;
  field of view stops at 120; visual effects start on and switch emitters off
  and on; another player's swing moves the weld that holds their sword (the
  bug where friends saw you swing a sword that never moved), with the trail
  following the effects setting; hitbox outlines appear and go; the auto
  clicker sends one plain slash, never through the cooldown, never on the
  plaza, with CPS held between 1 and 3; and every shop row has a 3D icon and
  no glow box.
- **boot** runs the real `init.server.luau`, with broken leftover modules
  planted in the place, and checks they are cleaned up and nothing is
  reported as an error.

What it cannot do is render anything: it proves the models are built as
intended, not that they look right.

## Known rough edges

- Renaming `SAVE.STORE_NAME` in Config starts everyone from zero. Don't
  change it once players have progress.
- Settings are not saved;
  they reset each visit.
- Lune's own `CFrame.lookAt` points parts at the mirror image of their target.
  Roblox's is right, so the game is unaffected, but the smoke test swaps in a
  correct one so its stand-in world matches Roblox.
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
