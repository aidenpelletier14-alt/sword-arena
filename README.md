# SwordArena

A free-for-all Roblox sword fighting game. One dome floating in the sky,
everyone armed, no rounds — stay alive, earn time, buy better swords.

Built with [Rojo](https://rojo.space) — the Luau lives in `src/` as real files
and syncs into Roblox Studio.

## Getting it running

1. **Install the toolchain** (once). Versions are pinned in `rokit.toml`:

   ```bash
   rokit install
   ```

   Or just download `rojo.exe` from [the Rojo releases](https://github.com/rojo-rbx/rojo/releases)
   and drop it in this folder — Rojo alone is enough to play.

2. **Install the Studio plugin**: `rojo plugin install`

3. **Start syncing**: `rojo serve` (leave it running)

4. **In Studio**: new baseplate → Plugins → Rojo → Connect → press Play.

Solo works. There are no rounds and no minimum player count, so a single
player drops straight into the dome, armed.

## How to play

- Click to **slash**, double-click for a **heavy strike** — more damage and a
  longer cooldown. It hits where you stand; it does not move you.
- **Time** is your currency, shown at the top of the screen. You earn 1 for
  every second you are alive, anywhere. Out on the floor the band you stand
  in multiplies it — **2x** past 75 studs (green), **3x** past 112 (red) —
  so the further you go from safety, the faster it comes in.
- **Wings** turn up rarely somewhere on the floor, glowing, with their name
  hovering over them and a ring of light beneath. Walk up and hold the prompt
  to collect them. **Red Wings** are rare; **Golden Wings** are legendary and
  turn up a third as often. They sit on your back, about 6 studs tip to tip,
  for the rest of the session — through deaths — and everyone sees an
  announcement when a pair appears and when someone claims them. Cosmetic
  only.
- Buy swords two ways: the **SWORDS** tab on the right edge of the screen, or
  by walking up to the podium holding it on the plaza and pressing the prompt.
  Both go through the same server-side check. Purchases last for the session.
- You spawn standing on the glass pad in the middle of the **plaza**, under a
  shimmering safe-zone bubble. Inside it nobody can hurt you and you cannot
  hurt anyone. Step outside and PvP is live — the HUD switches from SAFE ZONE
  to PVP ENABLED. You also get 3 seconds of spawn protection, which drops the
  moment you swing.

### The swords

| Sword | Cost | Slash | Heavy | Cooldown | Look | Effect |
| --- | --- | --- | --- | --- | --- | --- |
| Regular | free | 25 | 50 | 0.50s | Polished silver edges, steel spine, gold guard and pommel | — |
| Fire | 500 | 38 | 70 | 0.60s | Glowing orange edges over a dark red spine, in flames, amber jewel | Burns the target: 6 damage/sec for 4s |
| Void | 1.5k | 34 | 66 | 0.35s | Near-black blade with pale chips, dark wisps, violet jewel | Longest reach, heals you for 35% of damage dealt |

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

### The systems

| Module | Job |
| --- | --- |
| `server/Systems/SwordService` | Builds swords and plaza podiums, validates swings, hit detection, damage, effects, purchases, kill credit |
| `server/Systems/TimeService` | Owns the time balance: earning, ring multipliers, spending, the alive timer |
| `server/Systems/ArenaService` | Generates the arena, wall, roof, plaza and decorations; owns the spawn and the safe-zone test |
| `server/Systems/WingService` | Rolls rare wing pickups onto the floor, handles collecting them, keeps them on through respawns |
| `server/Systems/StatsService` | Session-only leaderstats (Kills, Time) |
| `client/Controllers/SwordController` | Mouse input, swing animation and sound, hit feedback |
| `client/Controllers/HudController` | Alive timer, time balance, sword shop, kill feed |

Only `TimeService` can create or destroy time. `SwordService` asks it to spend
and treats a `false` return as "the purchase did not happen", so there is one
place to audit the economy.

### Why the client has no authority

The client sends two things: `"Slash"` or `"Lunge"`, and the id of a sword it
wants. It does not send a target, a position, a damage number, or a price.

Sword stats and costs are read from `Config` server-side on every use, swing
damage comes from the tool actually in the player's hand rather than the menu
selection, and the hitbox runs on the server — a box swept in front of the
attacker plus a raycast so swings don't reach through walls. Requests that
break the rules are dropped silently rather than punished, because a laggy
player and a cheater look identical from the server's side.

So rewriting `SwordController` gets an exploiter nothing but the ability to
swing at the legal rate from where they already are. They cannot pick a
victim, reach further, hit harder, swing faster, or get a sword free.

## Tuning it

Nearly everything is in `src/shared/Config.luau`: every sword's damage,
cooldowns, reach, cost and effects; ring radii and multipliers; time per
second; dome size and density; spawn protection.

## Replacing the placeholder art

The dome and the sword models are generated in code so the game is playable
before you build anything.

- **The arena** has a 150-stud radius (300 across) with a solid 15-stud ice
  wall around the rim, and a glass roof springing from the top of it: one
  flat pane per lattice cell, since Roblox has no curved surface. The glass is
  solid, so there is no way out over the top either. `DOME_RIBS` and
  `DOME_SEGMENTS` set how smooth the roof looks. The whole place comes to
  about 810 anchored parts.
- **The Christmas dressing** — trees, candy canes, presents, fairy lights and
  the snowfall emitter — is all in `buildDecorations()` and
  `buildTree()`/`buildGift()`/`buildCandyCane()`. Delete the call to drop the
  theme without touching anything else. Roblox has no cone primitive, so a
  tree is stacked cylinders of decreasing radius.
- **No baseplate.** Roblox's default Baseplate and SpawnLocation are deleted
  at startup and the dome floats at Y=500, so there is nothing underneath it.
  Set `WORLD.CLEAR_DEFAULT_BASEPLATE = false` to keep them. The baseplate is
  matched by name *or* by being over 400 studs wide, so a renamed one still
  goes; anything in the `Arena` folder is left alone.
- **Your own arena**: build it, name the model `Arena`, give it its own
  `SpawnLocation`, and set `ARENA.GENERATE_PLACEHOLDER = false`.
- **The swords** are assembled from welded parts, so they need no uploaded
  meshes: a round wrapped grip, ball pommel, straight crossguard with ball
  ends, and a two-layer blade — a wide thin plate for the edges and a narrower
  thicker spine down the middle — finished with a point made of two mirrored
  WedgeParts. The paid swords add a jewel in the guard and particles. The
  `Handle` is an invisible core in the middle of the grip, which is why
  `tool.Grip` only has to stand the sword upright. To use a real model,
  replace the lot with a `MeshPart` named `Handle`; nothing else in the file
  cares how the sword is shaped.
- **The wings** are built the same way in `WingService.buildWings()`: five
  neon feathers a side, fanned from the shoulder and swept back, with bright
  tips. `WINGS.SPAN` sets their size; the odds and timings are beside it.
- **Sounds and animations**: the IDs in `Config.ASSETS` are the classic Roblox
  sword assets, and all are optional — if one fails to load the game still
  plays, just without that sound or pose.
- **Shop icons** are drawn from Frames, not images, so the UI needs no
  uploaded assets. See `drawSword()` in `HudController`.

## Checks

```bash
stylua src
```

```bash
selene src
```

CI runs both on every push and pull request.

A smoke test actually **executes** the server systems and the client HUD
against a Rojo-built place, using [Lune](https://lune-org.github.io/docs) to
stand in for Roblox. Lune checks every property name and enum value against
the real Roblox API, so it catches the runtime errors a type-checker cannot —
a misspelt property, a wrong enum, a call Roblox will refuse:

```bash
rojo build default.project.json -o smoke.rbxl
```

```bash
lune run tools/smoke.luau smoke.rbxl
```

```bash
lune run tools/smoke.luau smoke.rbxl client
```

The server run starts from a workspace that looks like a fresh *File → New →
Baseplate* place, then checks that the default baseplate and spawn are gone,
Terrain is untouched, the arena and podiums exist, and the spawn pad is solid
and flush with the deck. It then spawns a wing pickup, puts wings on a
stand-in player and measures their span, and gives that player a sword and
checks its parts. What it cannot do is render anything — it proves the
models are built as intended, not that they look right.

## Known rough edges

- Nothing is saved. Time, kills and unlocked swords all reset when a player
  leaves, by design.
- Combat logic lives inside `SwordService` alongside the Roblox API calls, so
  it can't be unit-tested as-is. Pulling the cooldown and hitbox maths into a
  pure module in `src/shared/` is the natural next step for TestEZ coverage.
- Spawn protection is a plain ForceField, so a player who never swings is
  invulnerable until they do. The plaza safe zone is separate and always on.
- The podium swords are static. Spinning them would mean replicating a CFrame
  every frame from the server; doing it in a client controller instead would
  be nearly free, and is the right way if you want the motion.
- Each module is required inside its own `pcall`, so a stale ModuleScript left
  behind in Studio is skipped rather than killing the whole server script.
- In Studio, **any server startup failure is printed in red in the top-left
  corner of the screen**, not just in Output. If the game ever looks
  half-built, that text is the first thing to read.
- `CharacterAutoLoads` is switched off during bootstrap and back on once every
  system has started, so nobody is placed before the dome exists. If a system
  hangs in `init()`, nobody spawns at all — look for a warning in the server
  Output rather than assuming the place is broken.
