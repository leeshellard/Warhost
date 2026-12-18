# Warhost

A native macOS mass-battle simulator written in Swift and Metal. Thousands of soldiers, ten factions, from medieval knights to tanks, robots, aliens and dragons.

![Warhost interface](screenshots/interface.jpg)

![Swordsmen advancing](screenshots/swordsmen-advance.jpg)

## Factions

Kingdom · Legion · Horde · Undead · Arcane · Gunpowder · Modern · Robots · Aliens · Beasts. There are 52 unit types in all, including flying units: dragons, wyverns, helicopters, drones and saucers.

## Features

- Simulates tens of thousands of units across multiple threads, with a spatial grid
- Metal renderer: HDR, bloom, ACES tonemapping, soft shadows, GPU grass, fog and a procedural sky
- Jointed soldier models with materials (metal, cloth, leather, skin, hair) and per-soldier variety
- Five map styles and several preset scenarios

## Build

Needs macOS 11 or later and the Xcode Command Line Tools (`xcode-select --install`).

```bash
./build.sh
open build/Warhost.app
```

## Controls

Click or drag to deploy · right-drag to rotate · WASD to move · scroll to zoom · Space to start or pause · C for the cinematic camera.
