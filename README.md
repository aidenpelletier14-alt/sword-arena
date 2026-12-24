# SwordArena

A free-for-all Christmas sword fighting game for Roblox. A snowfield under a
glass dome, a safe spawn plaza in the middle, and time — earned out on the
snow — to spend on better swords.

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
  gates and PvP is on. The HUD says which you are in.
- **Time** is your currency, shown at the top of the screen. You earn 1 for
  every second you spend alive out on the snow.
- **Time zones** appear at random spots on the snow: a glowing ring with a sign
  over it counting down. Stand inside a **gold** ring for **2x** time, or a
  **red** one — rarer — for **3x**. Up to two exist at once; each lasts a minute.
- Click to **slash**, double-click for a **heavy strike** — more damage, longer
  cooldown, and it hits where you stand.
- **Buy swords** at the pads along the back of the plaza (walk up and hold the
  prompt), or from the **SWORDS** tab on the right edge of the screen. Both go
  through the same server-side check. Purchases last for the session.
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
| `server/Systems/TimeService` | Owns the time balance: earning, spending, and what a second is worth where you stand |
| `server/Systems/ZoneService` | Spawns, counts down and clears the 2x and 3x time zones |
| `server/Systems/StatsService` | Session-only leaderstats (Kills, Time) |
| `client/Controllers/SwordController` | Mouse input, swing animation and sound, hit feedback |
| `client/Controllers/HudController` | Time balance, zone status, sword shop, kill feed |

Only `TimeService` can create or destroy time. `SwordService` asks it to spend
and treats a `false` return as "the purchase did not happen", so there is one
place to audit the economy.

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

## Tuning it

Nearly everything is in `src/shared/Config.luau`: every sword's damage,
cooldowns, reach, cost, effects and proportions; time per second; how often
zones appear, how long they last, how big they are and what they pay; arena
size, plaza size and roof density; spawn protection.

## The art

Everything is generated in code, so the place is playable before you build
anything, and needs no uploaded assets.

- **One style throughout**: low-poly Christmas in a fixed palette — snow
  white, pine green, deep red, warm gold — set at the top of `ArenaService`.
  Things are grouped on purpose: the presents are piled under the big tree,
  the lights run along the wall.
- **The arena** has a 175-stud radius (350 across), a solid 15-stud ice wall
  with string lights along the top, and a glass roof springing from it. The
  glass is solid, so there is no way out over the top. About 1,240 anchored
  parts in total.
- **The plaza** is an 80-stud checker square with a candy-stripe curb, a
  candy-cane gate on each side reading SAFE ZONE, a big decorated tree with
  presents in one corner, and the sword pads along the back.
- **Pines** are stacked octagonal tiers — two square slabs per tier, one turned
  45° — each with its own cap of snow. Roblox has no cone primitive.
- **Swords** share one builder in `SwordService` and differ only in their
  numbers in `Config` and their guard style (`Crescent`, `Twisted`, `Cross`).
  The blade is a core plate with a WedgePart on each edge for the taper, a
  diamond ridge down the middle, and two mirrored WedgeParts for the point.
  The `Handle` is an invisible core inside the grip. To use a real model,
  replace it all with a `MeshPart` named `Handle`.
- **Sounds and animations** use the classic Roblox sword asset IDs in
  `Config.ASSETS`. All optional — if one fails to load the game still plays.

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
  solid and flush with the plaza. It spawns zones and checks that time is 0 on
  the plaza, 1 on open snow and 3 in a red zone. It gives a stand-in player a
  sword and measures which way each guard bends.
- **client** builds the whole HUD and opens and closes the shop.
- **boot** runs the real `init.server.luau`, with broken leftover modules
  planted in the place, and checks they are cleaned up and nothing is
  reported as an error.

What it cannot do is render anything: it proves the models are built as
intended, not that they look right.

## Known rough edges

- Nothing is saved. Time, kills and unlocked swords all reset when a player
  leaves, by design.
- Spawn protection is a plain ForceField, so a player who never swings is
  invulnerable until they do. The plaza is separate and always safe.
- Each module is required in its own `pcall`, so one broken module cannot take
  down the rest. In Studio, **any server startup failure is printed in red in
  the top-left corner of the screen**. If the game ever looks half-built, that
  text is the first thing to read.
- Modules from older versions that Rojo left in the place (`RoundService`,
  `WingService`) are deleted at startup instead of failing.
- The podium swords are static. Spinning them would mean replicating a CFrame
  every frame from the server; a client controller could do it for free.
