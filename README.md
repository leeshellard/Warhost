# Warhost

A native macOS mass-battle simulator written in Swift and Metal. Thousands of soldiers, sixteen factions, from medieval knights to samurai, pirates, zombies, dinosaurs, tanks, robots, aliens and dragons, plus your own custom units.

![Warhost interface](screenshots/interface.jpg)

![Swordsmen advancing](screenshots/swordsmen-advance.jpg)

## Factions

Kingdom · Legion · Horde · Undead · Arcane · Gunpowder · Modern · Robots · Aliens · Beasts · Samurai · Vikings · Pirates · Zombies · Dinosaurs · Space Marines. There are 84 unit types in all, including flying units: dragons, wyverns, pteranodons, helicopters, gunships, drones and saucers.

- **Zombies** spread: soldiers they kill rise again as shamblers on the zombie side, and bloaters burst when killed.
- **All Factions Brawl** gives each army a random mix of units drawn from every faction.
- **My Units** is the unit maker: pick a body (soldier, horse, wolf or elephant rider, raptor, T-Rex, triceratops), weapon, headgear, shield, colours, size and stats. Designs are saved between launches.

## Features

- Simulates tens of thousands of units across multiple threads, with a spatial grid
- Metal renderer: HDR, bloom, ACES tonemapping, soft shadows, GPU grass, fog and a procedural sky
- Jointed soldier models with materials (metal, cloth, leather, skin, hair) and per-soldier variety
- Five map styles and twelve preset scenarios
- Battlefield atmosphere: dust from charges, wind-blown smoke that lingers, light shafts through the haze, and ground that turns to mud, scorch marks and blood as the fight goes on
- Replays: scrub back through any battle (⌘Y) and fly the camera around while it plays
- Screenshots (⇧⌘S) saved to Pictures › Warhost and copied to the clipboard, with a Share button
- Sound, all synthesised in code: clashing swords, gunfire, explosions, roars, war cries, battle din and a war-drum soundtrack, with separate volume controls
- Graphics quality setting (Low / Medium / High / Ultra, or Auto, which adjusts to keep the game smooth)

## Performance

10,000-soldier Epic battle on an M1 MacBook Pro at full Retina resolution:

| Quality | fps |
|---|---|
| Low | 61–65 |
| Medium | 52–55 |
| High | 42 |
| Ultra | 28–29 |

Measured over three 8-second runs at each setting, with the display at 60 Hz. Expect lower figures once the laptop is hot: High has dropped to about 32 fps.

Run a benchmark yourself with `WARHOST_BENCH=6,15 WARHOST_QUALITY=high build/Warhost.app/Contents/MacOS/Warhost` (scenario number, seconds). Benchmarks run with sound off. The other developer switches are listed in `Sources/TestOptions.swift`.

## Build

Needs macOS 11 or later and the Xcode Command Line Tools (`xcode-select --install`).

```bash
./build.sh
open build/Warhost.app
```

## Controls

Click or drag to deploy · right-drag to rotate · WASD to move · scroll to zoom · Space to start or pause · C for the cinematic camera.
