# SwordArena

A round-based Roblox sword fighting game. Classic slash-and-lunge combat in a
last-one-standing arena, built server-authoritative from the start.

Built with [Rojo](https://rojo.space) — the Luau lives in `src/` as real files
and syncs into Roblox Studio.

## Getting it running

1. **Install the toolchain** (once, globally). The versions are pinned in
   `rokit.toml`:

   ```bash
   rokit install
   ```

   If you don't have Rokit yet, get it from
   [rojo-rbx/rokit](https://github.com/rojo-rbx/rokit), or install Rojo on its
   own from [rojo.space](https://rojo.space).

2. **Install the Rojo plugin in Studio** — run `rojo plugin install`, or get it
   from the Roblox plugin marketplace.

3. **Start syncing** from this folder:

   ```bash
   rojo serve
   ```

4. **In Studio**: open a new baseplate, open the Rojo plugin, click Connect.
   The `src/` tree appears under ReplicatedStorage, ServerScriptService and
   StarterPlayer.

5. **Press Play.** The lobby and arena build themselves, so there is nothing to
   model before you can test. You need two players for a match to start, so use
   **Test → Clients and Servers → 2 players** rather than solo Play.

## How to play

- Click to **slash**, double-click to **lunge** (more damage, leaps forward,
  longer cooldown).
- Pick a sword from the **OTHER SWORDS** panel on the right. Switching
  mid-match swaps the blade in your hands immediately.
- **Time** is the score: 1 per second alive and armed inside the dome. You
  earn nothing between matches or after being eliminated, because that is when
  your sword is taken away. Stand in the
  orange ring for **2x** and the gold centre for **3x** — closer to the middle
  pays more and hides you less.
- Last fighter standing wins the round. Die and you respawn in the dome
  unarmed, as a spectator, until the next match starts.
- `MIN_PLAYERS` is 1, so you can test alone. A solo match runs the full clock
  instead of ending instantly.

### The swords

| Sword | Slash | Lunge | Swing cooldown | Feel |
| --- | --- | --- | --- | --- |
| Regular | 25 | 50 | 0.50s | Balanced, 4 slashes to kill |
| Fire | 34 | 65 | 0.75s | Heavy hitter, slower |
| Void | 18 | 38 | 0.32s | Fast and long, hits softer |

## How it is put together

```text
src/shared   → ReplicatedStorage/Shared    types, config, remote registry
src/server   → ServerScriptService/Server  authoritative game systems
src/client   → StarterPlayerScripts/Client input, effects, HUD
```

Both entry points use a two-phase bootstrap: every module's `init()` runs
first, then every `start()`. That way `start()` can assume everything else has
finished wiring itself up. New systems are picked up automatically — drop a
ModuleScript into `src/server/Systems/` or `src/client/Controllers/` that
returns a table with `init` and/or `start`.

### The systems

| Module | Job |
| --- | --- |
| `server/Systems/SwordService` | Builds the sword, validates swings, runs hit detection, applies damage, credits kills |
| `server/Systems/RoundService` | The match loop: intermission → fight → winner → lobby |
| `server/Systems/ArenaService` | Generates the lobby and arena, holds spawn points, teleports players |
| `server/Systems/TimeService` | Awards time per second to armed players in the dome, applies ring multipliers |
| `server/Systems/StatsService` | Session-only leaderstats (Kills, Wins, Time) |
| `client/Controllers/SwordController` | Mouse input, swing animation and sound, hit feedback |
| `client/Controllers/HudController` | Time counter, round timer, winner banner, kill feed, sword panel |

### Why the client has no authority

The client sends two things: `"Slash"` or `"Lunge"`, and the id of a sword it
would like. It does not send a target, a position, or a damage number, and the
sword id is looked up in `Config.SWORDS` rather than trusted — an unknown id is
dropped. Swing damage is read from the tool actually in the player's hand, not
from whatever they last clicked in the menu. The server runs the hitbox itself
(`workspace:GetPartBoundsInBox` in front of the attacker, plus a raycast so
swings don't pass through walls), enforces the cooldowns, and checks the sword
is really equipped.

So the worst an exploiter can do by rewriting `SwordController` is swing at the
legal rate, from wherever they legitimately are. They cannot pick a victim,
reach further, hit harder, or swing faster. Requests that break the rules are
dropped silently rather than punished, because a laggy player and a cheater
look identical from the server's side.

## Tuning it

Almost everything you'd want to change is in `src/shared/Config.luau`: damage,
cooldowns, hitbox size and reach, lunge power, round and intermission length,
minimum players, arena size and spawn count.

## Replacing the placeholder art

The arena, the lobby and the sword are all generated in code so the game is
playable before you build anything.

- **Your own arena**: build it in Studio, name the model `Arena`, put parts
  named `ArenaSpawn` where fighters should start, and set
  `ARENA.GENERATE_PLACEHOLDER = false` in `Config.luau`.
- **The dome** is a lattice of straight segments approximating a hemisphere,
  since Roblox has no hollow-dome primitive. `DOME_RIBS`, `DOME_SEGMENTS` and
  `DOME_RINGS` control how dense it is. It does not collide — an invisible
  wall around the rim is what keeps fighters in.
- **There is no lobby.** Players spawn, wait and fight inside the dome.
  Roblox's default Baseplate and SpawnLocation are deleted at startup, so the
  dome is the only thing in the world — set
  `WORLD.CLEAR_DEFAULT_BASEPLATE = false` to keep them. The baseplate is
  matched by name *or* by being over 400 studs wide, so a renamed one still
  goes; anything inside the `Arena` folder is left alone.
- **Your own sword**: replace the parts in `SwordService.buildSword()` with a
  `MeshPart` handle. Keep it named `Handle`, and expect to nudge `tool.Grip`
  until the blade sits right in the hand.
- **Sounds and animations**: the IDs in `Config.ASSETS` are the classic Roblox
  sword assets. All of them are optional — if one fails to load the game still
  plays, just without that sound or pose. Swap in your own uploads any time.

## Checks

```bash
stylua src
```

```bash
selene src
```

```bash
rojo sourcemap default.project.json --output sourcemap.json
```

CI runs the formatter and linter on every push and pull request.

## Known rough edges

- A draw is possible: if the clock runs out with several fighters alive, nobody
  gets the win. The tiebreak is a clearly marked block at the end of
  `RoundService.runMatch()` if you want most-kills or sudden-death instead.
- Combat logic lives inside `SwordService` alongside the Roblox API calls, so
  it can't be unit-tested as-is. Pulling the cooldown and hitbox maths into a
  pure module in `src/shared/` is the natural next step if you want TestEZ
  coverage.
- Nothing is saved. Kills, Wins and Time reset when a player leaves, by design.
- All three swords are free to select. Time accumulates but does not yet buy
  anything — wiring Fire and Void to a time cost is a small change in
  `SwordService.onSwordRequested()`.
