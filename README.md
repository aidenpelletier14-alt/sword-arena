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

- Click to **slash**, double-click to **lunge** — more damage, leaps forward,
  longer cooldown.
- **Time** is the score and the currency: 1 per second alive inside the dome.
  Stand in the orange ring (120 studs out) for **2x**, the gold centre
  (50 studs) for **3x**. The HUD
  shows how long this life has lasted and your banked total.
- Click the **SWORDS** tab on the right edge to open the shop. Click a locked
  sword to buy it, an owned one to equip it, and the X to close. Purchases
  last for the session.
- You spawn on the pad in the middle of the dome with 3 seconds of spawn
  protection, which drops the moment you swing.

### The swords

| Sword | Cost | Slash | Lunge | Cooldown | Look | Effect |
| --- | --- | --- | --- | --- | --- | --- |
| Regular | free | 25 | 50 | 0.50s | Silver blade, gold crossguard, wrapped grip | — |
| Fire | 500 | 38 | 70 | 0.60s | Dark red blade wreathed in flame | Burns the target: 6 damage/sec for 4s |
| Void | 1.5k | 34 | 66 | 0.35s | Black blade with pale chips broken from the edge | Longest reach, heals you for 35% of damage dealt |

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
| `server/Systems/SwordService` | Builds swords, validates swings, hit detection, damage, effects, purchases, kill credit |
| `server/Systems/TimeService` | Owns the time balance: earning, ring multipliers, spending, the alive timer |
| `server/Systems/ArenaService` | Generates the dome, deletes Roblox's default scene, owns the spawn pad |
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

- **The dome** has a 250-stud radius: a metal lattice plus a glass shell of
  one flat panel per lattice cell, since Roblox has no curved surface.
  `DOME_RIBS` and `DOME_SEGMENTS` set how smooth it looks and roughly double
  the part count between them — 24x12 comes to about 750 parts, all anchored.
  The glass is **solid**, so the shell is the barrier in every direction,
  including straight up. An invisible wall closes the seams near the floor,
  where flat panels meeting on a curve leave hairline gaps.
- **No baseplate.** Roblox's default Baseplate and SpawnLocation are deleted
  at startup and the dome floats at Y=500, so there is nothing underneath it.
  Set `WORLD.CLEAR_DEFAULT_BASEPLATE = false` to keep them. The baseplate is
  matched by name *or* by being over 400 studs wide, so a renamed one still
  goes; anything in the `Arena` folder is left alone.
- **Your own arena**: build it, name the model `Arena`, give it its own
  `SpawnLocation`, and set `ARENA.GENERATE_PLACEHOLDER = false`.
- **The swords** are assembled from about fifteen welded parts each — grip,
  wrap bands, pommel, crossguard with angled wings, ricasso, blade, fuller and
  a three-step tapered tip — so they need no uploaded meshes. The `Handle`
  *is* the grip, which is why `tool.Grip` is near-identity. To use a real
  model, replace the lot with a `MeshPart` named `Handle`; nothing else in the
  file cares how the sword is shaped. Expect to nudge `tool.Grip` either way.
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

## Known rough edges

- Nothing is saved. Time, kills and unlocked swords all reset when a player
  leaves, by design.
- Combat logic lives inside `SwordService` alongside the Roblox API calls, so
  it can't be unit-tested as-is. Pulling the cooldown and hitbox maths into a
  pure module in `src/shared/` is the natural next step for TestEZ coverage.
- Spawn protection is a plain ForceField, so a player who never swings is
  invulnerable until they do.
- Each module is required inside its own `pcall`, so a stale ModuleScript left
  behind in Studio warns and is skipped rather than killing the whole server
  script. If a system is missing in game, check the server Output for
  `could not load`.
- `CharacterAutoLoads` is switched off during bootstrap and back on once every
  system has started, so nobody is placed before the dome exists. If a system
  hangs in `init()`, nobody spawns at all — look for a warning in the server
  Output rather than assuming the place is broken.
