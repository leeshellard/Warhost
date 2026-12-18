import Foundation
import simd

enum Faction: Int, CaseIterable, Identifiable {
    case kingdom, legion, horde, undead, arcane, gunpowder, modern, robots, aliens, beasts
    var id: Int { rawValue }
    var name: String {
        switch self {
        case .kingdom: return "Kingdom"
        case .legion: return "Legion"
        case .horde: return "Horde"
        case .undead: return "Undead"
        case .arcane: return "Arcane"
        case .gunpowder: return "Gunpowder"
        case .modern: return "Modern"
        case .robots: return "Robots"
        case .aliens: return "Aliens"
        case .beasts: return "Beasts"
        }
    }
    var symbol: String {
        switch self {
        case .kingdom: return "crown"
        case .legion: return "shield"
        case .horde: return "flame"
        case .undead: return "moon"
        case .arcane: return "sparkles"
        case .gunpowder: return "burst"
        case .modern: return "airplane"
        case .robots: return "cpu"
        case .aliens: return "antenna.radiowaves.left.and.right"
        case .beasts: return "tortoise.fill"
        }
    }
}

enum Role: String {
    case melee = "Melee", ranged = "Ranged", cavalry = "Cavalry", giant = "Giant", siege = "Siege", caster = "Caster", hero = "Hero", vehicle = "Vehicle", flying = "Flying"
}

enum WeaponKind { case none, sword, spear, pike, lance, axe, club, hammer, bow, crossbow, staff, musket, sling, scythe, bomb, rifle, heavyGun, rocketLauncher, laserGun, plasmaGun, blades, claws }
enum ShieldKind { case none, round, kite, tower }
enum HeadKind { case bare, cap, helmet, horned, plumed, hood, wizardHat, skull, crown, tricorn, bearskin, greatHelm, combatHelmet, robot, alien, cyclops, bull }
enum MountKind { case none, horse, wolf, elephant }
enum BodyKind { case humanoid, cannon, catapult, tank, dragon, saucer, helicopter, drone }

enum ProjectileKind: Int, CaseIterable {
    case arrow, bolt, stone, fireball, bullet, boulder, cannonball, bomb, magic, shell, laser, plasma, rocket
}

struct UnitStats {
    var hp: Float
    var damage: Float
    var armor: Float = 0          // fraction of damage ignored
    var range: Float = 1.3        // attack reach beyond both radii
    var cooldown: Float = 1.0
    var speed: Float = 3.0
    var radius: Float = 0.45
    var mass: Float = 1
    var chargeBonus: Float = 1    // damage multiplier when hitting at speed
    var bonusVsMounted: Float = 1
    var splash: Float = 0         // melee/projectile area radius
    var knockback: Float = 0
    var projectile: ProjectileKind? = nil
    var projectileSpeed: Float = 30
    var spread: Float = 0.04      // aiming error, fraction of distance
    var minRange: Float = 0
    var flyHeight: Float = 0       // cruise altitude for flying units
    var attackAltitude: Float = 0  // altitude while attacking (low enough to be hit)
    var isFlying: Bool { flyHeight > 0 }
}

struct UnitVisual {
    var scale: Float = 1
    var skin: float3 = rgb(0xE0B08A)
    var armor: float3 = rgb(0x8A8F98)
    var legs: float3 = rgb(0x4A3B2C)
    var head: HeadKind = .bare
    var weapon: WeaponKind = .sword
    var shield: ShieldKind = .none
    var mount: MountKind = .none
    var mountColor: float3 = rgb(0x6B4A2E)
    var body: BodyKind = .humanoid
    var bulk: Float = 1
    var cape = false
    var armored = false
    var glow: float3 = float3(0, 0, 0)
}

struct UnitType: Identifiable {
    let id: Int
    let name: String
    let faction: Faction
    let role: Role
    let blurb: String
    let stats: UnitStats
    let visual: UnitVisual
    let defaultCount: Int
    var isMounted: Bool { visual.mount != .none }
    var height: Float {
        switch visual.body {
        case .tank: return 2.6 * visual.scale
        case .dragon: return 3.2 * visual.scale
        case .saucer: return 1.8 * visual.scale
        case .helicopter: return 2.8 * visual.scale
        case .drone: return 1.0 * visual.scale
        default: return (visual.mount == .none ? 1.85 : (visual.mount == .elephant ? 4.2 : 2.6)) * visual.scale
        }
    }
}

enum UnitCatalog {
    static let all: [UnitType] = build()
    static func units(of faction: Faction) -> [UnitType] { all.filter { $0.faction == faction } }
    static func named(_ n: String) -> Int { all.first(where: { $0.name == n })!.id }

    private static func build() -> [UnitType] {
        var list: [UnitType] = []
        func add(_ name: String, _ f: Faction, _ role: Role, _ blurb: String, count: Int, _ s: UnitStats, _ v: UnitVisual) {
            list.append(UnitType(id: list.count, name: name, faction: f, role: role, blurb: blurb, stats: s, visual: v, defaultCount: count))
        }
        let steel = rgb(0x9DA3AD), darkSteel = rgb(0x50555E), leather = rgb(0x7A5232), gold = rgb(0xD9A93A)
        let orcSkin = rgb(0x6C8A3C), goblinSkin = rgb(0x8BA34A), bone = rgb(0xE6DDC4), rotten = rgb(0x7F8E6A)

        // KINGDOM
        add("Peasant", .kingdom, .melee, "Cheap, numerous and brave-ish.", count: 120,
            UnitStats(hp: 55, damage: 8, range: 1.6, cooldown: 1.1, speed: 3.3),
            UnitVisual(legs: rgb(0x6B5A44), head: .cap, weapon: .scythe, bulk: 0.95))
        add("Swordsman", .kingdom, .melee, "Steady line infantry with kite shields.", count: 80,
            UnitStats(hp: 115, damage: 14, armor: 0.3, cooldown: 0.9, speed: 3.0),
            UnitVisual(armor: steel, legs: darkSteel, head: .helmet, weapon: .sword, shield: .kite, armored: true))
        add("Spearman", .kingdom, .melee, "Long reach. Wrecks cavalry charges.", count: 80,
            UnitStats(hp: 105, damage: 12, armor: 0.25, range: 2.4, cooldown: 1.0, speed: 2.9, bonusVsMounted: 2.6),
            UnitVisual(armor: steel, legs: darkSteel, head: .helmet, weapon: .spear, shield: .round, armored: true))
        add("Archer", .kingdom, .ranged, "Volleys of arrows at long range.", count: 60,
            UnitStats(hp: 70, damage: 11, range: 60, cooldown: 2.0, speed: 3.1, projectile: .arrow, projectileSpeed: 34, spread: 0.06, minRange: 3),
            UnitVisual(legs: rgb(0x4E5A36), head: .hood, weapon: .bow))
        add("Crossbowman", .kingdom, .ranged, "Slow reload, armour-piercing bolts.", count: 50,
            UnitStats(hp: 90, damage: 30, armor: 0.2, range: 48, cooldown: 3.6, speed: 2.8, projectile: .bolt, projectileSpeed: 48, spread: 0.035, minRange: 3),
            UnitVisual(armor: steel, legs: darkSteel, head: .cap, weapon: .crossbow, armored: true))
        add("Knight", .kingdom, .cavalry, "Heavy lance cavalry. Devastating charge.", count: 30,
            UnitStats(hp: 280, damage: 24, armor: 0.5, range: 2.2, cooldown: 1.2, speed: 8.5, radius: 0.85, mass: 5, chargeBonus: 3.0, knockback: 2.5),
            UnitVisual(armor: steel, legs: steel, head: .greatHelm, weapon: .lance, shield: .kite, mount: .horse, mountColor: rgb(0xE8E4DC), armored: true))
        add("King", .kingdom, .hero, "A royal champion. Very hard to kill.", count: 1,
            UnitStats(hp: 1100, damage: 48, armor: 0.6, range: 1.8, cooldown: 0.8, speed: 3.4, radius: 0.55, mass: 3, splash: 1.6, knockback: 2),
            UnitVisual(scale: 1.18, armor: gold, legs: darkSteel, head: .crown, weapon: .sword, shield: .kite, cape: true, armored: true))

        // LEGION
        add("Legionary", .legion, .melee, "Disciplined, heavily shielded infantry.", count: 80,
            UnitStats(hp: 130, damage: 15, armor: 0.4, cooldown: 0.85, speed: 3.0),
            UnitVisual(armor: rgb(0xB48A4A), legs: leather, head: .plumed, weapon: .sword, shield: .tower, armored: true))
        add("Hoplite", .legion, .melee, "Spear wall. Strong against cavalry.", count: 80,
            UnitStats(hp: 125, damage: 13, armor: 0.4, range: 2.4, cooldown: 1.0, speed: 2.8, bonusVsMounted: 2.4),
            UnitVisual(armor: rgb(0xC0913C), legs: leather, head: .plumed, weapon: .spear, shield: .round, armored: true))
        add("Slinger", .legion, .ranged, "Fast, cheap stone throwers.", count: 60,
            UnitStats(hp: 60, damage: 9, range: 42, cooldown: 1.5, speed: 3.5, projectile: .stone, projectileSpeed: 30, spread: 0.07, minRange: 2),
            UnitVisual(legs: leather, head: .bare, weapon: .sling, bulk: 0.95))
        add("Equites", .legion, .cavalry, "Fast sword cavalry.", count: 30,
            UnitStats(hp: 210, damage: 20, armor: 0.35, range: 1.8, cooldown: 1.0, speed: 9, radius: 0.85, mass: 4, chargeBonus: 2.2, knockback: 1.5),
            UnitVisual(armor: rgb(0xB48A4A), legs: leather, head: .helmet, weapon: .sword, shield: .round, mount: .horse, mountColor: rgb(0x5A3A22), armored: true))
        add("War Elephant", .legion, .giant, "Tramples everything in its path.", count: 4,
            UnitStats(hp: 1600, damage: 55, armor: 0.35, range: 2.4, cooldown: 1.6, speed: 4.6, radius: 2.0, mass: 40, chargeBonus: 1.6, splash: 2.6, knockback: 5),
            UnitVisual(armor: rgb(0xB48A4A), legs: leather, head: .helmet, weapon: .spear, mount: .elephant, mountColor: rgb(0x8C8882)))
        add("Onager", .legion, .siege, "Catapult. Hurls boulders across the map.", count: 3,
            UnitStats(hp: 450, damage: 90, armor: 0.3, range: 140, cooldown: 7.5, speed: 1.2, radius: 1.5, mass: 30, splash: 4.0, knockback: 3, projectile: .boulder, projectileSpeed: 42, spread: 0.06, minRange: 20),
            UnitVisual(mountColor: rgb(0x6B4A2E), body: .catapult))

        // HORDE
        add("Goblin", .horde, .melee, "Tiny, fast and everywhere.", count: 150,
            UnitStats(hp: 40, damage: 7, range: 1.2, cooldown: 0.8, speed: 4.2, radius: 0.35, mass: 0.6),
            UnitVisual(scale: 0.72, skin: goblinSkin, legs: rgb(0x5A4630), head: .bare, weapon: .club, bulk: 0.9))
        add("Orc Warrior", .horde, .melee, "Big axes, bigger tempers.", count: 70,
            UnitStats(hp: 180, damage: 21, armor: 0.2, cooldown: 1.0, speed: 3.3, radius: 0.55, mass: 1.6),
            UnitVisual(scale: 1.15, skin: orcSkin, armor: darkSteel, legs: rgb(0x3E3226), head: .horned, weapon: .axe, bulk: 1.25, armored: true))
        add("Orc Archer", .horde, .ranged, "Crude bows, decent aim.", count: 50,
            UnitStats(hp: 110, damage: 12, armor: 0.1, range: 55, cooldown: 2.1, speed: 3.2, radius: 0.5, mass: 1.3, projectile: .arrow, projectileSpeed: 32, spread: 0.08, minRange: 3),
            UnitVisual(scale: 1.1, skin: orcSkin, legs: rgb(0x3E3226), head: .bare, weapon: .bow, bulk: 1.15))
        add("Wolf Rider", .horde, .cavalry, "Goblins on giant wolves.", count: 30,
            UnitStats(hp: 170, damage: 18, armor: 0.1, range: 1.6, cooldown: 0.8, speed: 10, radius: 0.75, mass: 3, chargeBonus: 2.0, knockback: 1),
            UnitVisual(scale: 0.95, skin: goblinSkin, legs: rgb(0x5A4630), head: .bare, weapon: .club, mount: .wolf, mountColor: rgb(0x5E5A55)))
        add("Troll", .horde, .giant, "Huge club, swats soldiers like flies.", count: 5,
            UnitStats(hp: 1300, damage: 60, armor: 0.2, range: 2.4, cooldown: 1.7, speed: 3.6, radius: 1.3, mass: 25, splash: 2.6, knockback: 6),
            UnitVisual(scale: 2.7, skin: rgb(0x6F7F72), legs: rgb(0x4A3B2C), head: .bare, weapon: .club, bulk: 1.4))

        // UNDEAD
        add("Skeleton", .undead, .melee, "Rattling hordes of bone.", count: 120,
            UnitStats(hp: 50, damage: 10, armor: 0.1, cooldown: 0.95, speed: 3.0, radius: 0.4),
            UnitVisual(skin: bone, legs: bone, head: .skull, weapon: .sword, shield: .round, bulk: 0.75))
        add("Skeleton Archer", .undead, .ranged, "Bony bowmen.", count: 60,
            UnitStats(hp: 45, damage: 10, range: 55, cooldown: 2.1, speed: 3.0, radius: 0.4, projectile: .arrow, projectileSpeed: 33, spread: 0.07, minRange: 3),
            UnitVisual(skin: bone, legs: bone, head: .skull, weapon: .bow, bulk: 0.75))
        add("Zombie", .undead, .melee, "Slow, tough, relentless.", count: 120,
            UnitStats(hp: 140, damage: 12, cooldown: 1.3, speed: 1.7),
            UnitVisual(skin: rotten, legs: rgb(0x3D3A33), head: .bare, weapon: .none, bulk: 1.05))
        add("Death Knight", .undead, .cavalry, "Cursed riders on black steeds.", count: 25,
            UnitStats(hp: 300, damage: 26, armor: 0.5, range: 2.0, cooldown: 1.1, speed: 8.5, radius: 0.85, mass: 5, chargeBonus: 2.6, knockback: 2.5),
            UnitVisual(skin: bone, armor: rgb(0x2C2D33), legs: rgb(0x2C2D33), head: .greatHelm, weapon: .scythe, mount: .horse, mountColor: rgb(0x1C1A1A), armored: true, glow: float3(0.3, 1.0, 0.5)))
        add("Necromancer", .undead, .caster, "Casts bolts and raises the fallen as zombies.", count: 6,
            UnitStats(hp: 160, damage: 22, range: 45, cooldown: 2.4, speed: 2.8, projectile: .magic, projectileSpeed: 26, spread: 0.03, minRange: 3),
            UnitVisual(skin: rgb(0xBFB8A8), legs: rgb(0x24222A), head: .hood, weapon: .staff, cape: true, glow: float3(0.3, 1.0, 0.4)))
        add("Bone Giant", .undead, .giant, "A towering colossus of bone.", count: 4,
            UnitStats(hp: 1500, damage: 65, armor: 0.3, range: 2.6, cooldown: 1.8, speed: 3.2, radius: 1.4, mass: 28, splash: 2.8, knockback: 6),
            UnitVisual(scale: 3.0, skin: bone, armor: darkSteel, legs: bone, head: .skull, weapon: .hammer, bulk: 1.0))

        // ARCANE
        add("Battle Mage", .arcane, .caster, "Fireballs that explode on impact.", count: 12,
            UnitStats(hp: 120, damage: 40, range: 55, cooldown: 3.5, speed: 2.9, splash: 3.2, knockback: 2, projectile: .fireball, projectileSpeed: 28, spread: 0.05, minRange: 5),
            UnitVisual(legs: rgb(0x2E2A55), head: .wizardHat, weapon: .staff, cape: true, glow: float3(1.0, 0.55, 0.15)))
        add("Spellblade", .arcane, .melee, "Elite enchanted swordsmen.", count: 40,
            UnitStats(hp: 170, damage: 22, armor: 0.35, cooldown: 0.7, speed: 3.6),
            UnitVisual(armor: rgb(0x6C7BC4), legs: rgb(0x2E2A55), head: .helmet, weapon: .sword, armored: true, glow: float3(0.4, 0.6, 1.0)))
        add("Stone Golem", .arcane, .giant, "Nearly unbreakable stone guardian.", count: 4,
            UnitStats(hp: 2200, damage: 50, armor: 0.55, range: 2.4, cooldown: 1.9, speed: 2.6, radius: 1.4, mass: 35, splash: 2.4, knockback: 5),
            UnitVisual(scale: 2.8, skin: rgb(0x8A8578), armor: rgb(0x6E6A60), legs: rgb(0x75716A), head: .bare, weapon: .none, bulk: 1.5, glow: float3(0.3, 0.8, 1.0)))
        add("Treant", .arcane, .giant, "An ancient, angry tree.", count: 4,
            UnitStats(hp: 1700, damage: 45, armor: 0.25, range: 3.0, cooldown: 1.6, speed: 2.4, radius: 1.5, mass: 30, splash: 3.0, knockback: 7),
            UnitVisual(scale: 3.4, skin: rgb(0x5C4128), armor: rgb(0x3F6B2A), legs: rgb(0x4A3420), head: .bare, weapon: .none, bulk: 1.2))

        // GUNPOWDER
        add("Musketeer", .gunpowder, .ranged, "Slow reload, deadly volleys.", count: 60,
            UnitStats(hp: 90, damage: 42, armor: 0.05, range: 62, cooldown: 5.0, speed: 2.9, projectile: .bullet, projectileSpeed: 140, spread: 0.035, minRange: 2),
            UnitVisual(armor: rgb(0x2B3A66), legs: rgb(0xE8E1D0), head: .tricorn, weapon: .musket))
        add("Pikeman", .gunpowder, .melee, "Very long pikes stop any charge.", count: 70,
            UnitStats(hp: 110, damage: 13, armor: 0.25, range: 3.6, cooldown: 1.1, speed: 2.7, bonusVsMounted: 3.0),
            UnitVisual(armor: steel, legs: rgb(0x6A5A3E), head: .helmet, weapon: .pike, armored: true))
        add("Grenadier", .gunpowder, .ranged, "Lobs bombs into packed ranks.", count: 30,
            UnitStats(hp: 110, damage: 34, armor: 0.1, range: 28, cooldown: 4.0, speed: 3.0, splash: 3.0, knockback: 2.5, projectile: .bomb, projectileSpeed: 18, spread: 0.08, minRange: 6),
            UnitVisual(armor: rgb(0x5A1E1E), legs: rgb(0xE8E1D0), head: .bearskin, weapon: .bomb))
        add("Cuirassier", .gunpowder, .cavalry, "Armoured heavy horse with sabres.", count: 30,
            UnitStats(hp: 250, damage: 22, armor: 0.45, range: 1.9, cooldown: 1.0, speed: 9, radius: 0.85, mass: 5, chargeBonus: 2.5, knockback: 2),
            UnitVisual(armor: steel, legs: rgb(0xE8E1D0), head: .helmet, weapon: .sword, mount: .horse, mountColor: rgb(0x3A2616), armored: true))
        add("Cannon", .gunpowder, .siege, "Cannonballs bounce through whole ranks.", count: 4,
            UnitStats(hp: 400, damage: 85, armor: 0.3, range: 160, cooldown: 6.5, speed: 1.2, radius: 1.4, mass: 30, splash: 1.8, knockback: 3, projectile: .cannonball, projectileSpeed: 75, spread: 0.03, minRange: 15),
            UnitVisual(armor: rgb(0x2E2E30), body: .cannon))

        // MODERN
        let olive = rgb(0x5B6440), khaki = rgb(0x8A8160), gunmetal = rgb(0x3A3D42)
        add("Rifleman", .modern, .ranged, "Accurate rifle fire at long range.", count: 80,
            UnitStats(hp: 100, damage: 24, armor: 0.15, range: 70, cooldown: 1.6, speed: 3.6, projectile: .bullet, projectileSpeed: 160, spread: 0.025, minRange: 1),
            UnitVisual(armor: olive, legs: khaki, head: .combatHelmet, weapon: .rifle, armored: true))
        add("Heavy Gunner", .modern, .ranged, "Machine gun. Sprays a hail of bullets.", count: 30,
            UnitStats(hp: 140, damage: 9, armor: 0.2, range: 60, cooldown: 0.22, speed: 3.0, radius: 0.5, mass: 1.4, projectile: .bullet, projectileSpeed: 150, spread: 0.06, minRange: 1),
            UnitVisual(armor: olive, legs: khaki, head: .combatHelmet, weapon: .heavyGun, bulk: 1.2, armored: true))
        add("Rocket Trooper", .modern, .ranged, "Explosive rockets. Good against giants and tanks.", count: 25,
            UnitStats(hp: 100, damage: 90, armor: 0.15, range: 60, cooldown: 5, speed: 3.2, splash: 2.5, knockback: 3, projectile: .rocket, projectileSpeed: 55, spread: 0.03, minRange: 4),
            UnitVisual(armor: olive, legs: khaki, head: .combatHelmet, weapon: .rocketLauncher, armored: true))
        add("Tank", .modern, .vehicle, "Armoured main battle tank. Explosive shells.", count: 4,
            UnitStats(hp: 2600, damage: 95, armor: 0.6, range: 95, cooldown: 4.5, speed: 4.5, radius: 2.2, mass: 60, splash: 3.5, knockback: 4, projectile: .shell, projectileSpeed: 110, spread: 0.02, minRange: 6),
            UnitVisual(armor: olive, body: .tank))
        add("Attack Helicopter", .modern, .flying, "Flies over the battle firing rockets.", count: 3,
            UnitStats(hp: 1200, damage: 45, armor: 0.35, range: 80, cooldown: 1.3, speed: 11, radius: 2.0, mass: 20, splash: 2.2, knockback: 2, projectile: .rocket, projectileSpeed: 60, spread: 0.05, minRange: 5, flyHeight: 18, attackAltitude: 7),
            UnitVisual(armor: gunmetal, body: .helicopter))

        // ROBOTS
        let chrome = rgb(0xB8C0C8), robotDark = rgb(0x4A5058)
        add("Battle Droid", .robots, .ranged, "Cheap laser-firing robots in huge numbers.", count: 100,
            UnitStats(hp: 85, damage: 13, armor: 0.25, range: 50, cooldown: 1.3, speed: 3.2, projectile: .laser, projectileSpeed: 120, spread: 0.05, minRange: 1),
            UnitVisual(skin: chrome, armor: robotDark, legs: chrome, head: .robot, weapon: .laserGun, bulk: 0.85, armored: true, glow: float3(1.0, 0.25, 0.2)))
        add("Sentinel", .robots, .melee, "Heavy robot with energy blades.", count: 50,
            UnitStats(hp: 280, damage: 26, armor: 0.5, range: 1.6, cooldown: 0.75, speed: 3.4, radius: 0.55, mass: 2.5),
            UnitVisual(scale: 1.2, skin: robotDark, armor: chrome, legs: robotDark, head: .robot, weapon: .blades, bulk: 1.25, armored: true, glow: float3(0.3, 0.8, 1.0)))
        add("Combat Drone", .robots, .flying, "Small flying laser drones.", count: 20,
            UnitStats(hp: 80, damage: 12, armor: 0.2, range: 40, cooldown: 1.0, speed: 8, radius: 0.6, mass: 1, projectile: .laser, projectileSpeed: 120, spread: 0.05, minRange: 1, flyHeight: 9, attackAltitude: 3.5),
            UnitVisual(armor: robotDark, body: .drone, glow: float3(1.0, 0.25, 0.2)))
        add("Titan Mech", .robots, .giant, "Giant war robot with a rocket pod.", count: 3,
            UnitStats(hp: 3200, damage: 60, armor: 0.55, range: 70, cooldown: 2.6, speed: 3.0, radius: 1.6, mass: 50, splash: 3, knockback: 3, projectile: .rocket, projectileSpeed: 55, spread: 0.04, minRange: 4),
            UnitVisual(scale: 3.2, skin: robotDark, armor: chrome, legs: robotDark, head: .robot, weapon: .rocketLauncher, bulk: 1.4, armored: true, glow: float3(1.0, 0.5, 0.1)))

        // ALIENS
        let alienSkin = rgb(0x8A9BA8), alienSuit = rgb(0x3E2F5C), alienGreen = float3(0.3, 1.0, 0.5)
        add("Xeno Drone", .aliens, .melee, "Fast, clawed alien swarmers.", count: 120,
            UnitStats(hp: 70, damage: 11, armor: 0.1, range: 1.2, cooldown: 0.6, speed: 5.0, radius: 0.4),
            UnitVisual(scale: 0.9, skin: rgb(0x5E4A6E), legs: rgb(0x4A3A58), head: .alien, weapon: .claws, bulk: 0.8, glow: float3(0.9, 0.3, 1.0)))
        add("Alien Trooper", .aliens, .ranged, "Green laser rifles.", count: 70,
            UnitStats(hp: 95, damage: 16, armor: 0.2, range: 55, cooldown: 1.4, speed: 3.4, projectile: .laser, projectileSpeed: 120, spread: 0.04, minRange: 1),
            UnitVisual(skin: alienSkin, armor: alienSuit, legs: alienSuit, head: .alien, weapon: .laserGun, armored: true, glow: alienGreen))
        add("Plasma Gunner", .aliens, .ranged, "Plasma bolts that explode on impact.", count: 25,
            UnitStats(hp: 120, damage: 45, armor: 0.2, range: 50, cooldown: 3.2, speed: 3.0, splash: 2.8, knockback: 2, projectile: .plasma, projectileSpeed: 45, spread: 0.04, minRange: 3),
            UnitVisual(skin: alienSkin, armor: alienSuit, legs: alienSuit, head: .alien, weapon: .plasmaGun, bulk: 1.1, armored: true, glow: float3(0.3, 0.9, 1.0)))
        add("Xeno Brute", .aliens, .giant, "A towering alien monster.", count: 4,
            UnitStats(hp: 1900, damage: 60, armor: 0.35, range: 2.6, cooldown: 1.4, speed: 4.0, radius: 1.4, mass: 30, splash: 2.6, knockback: 6),
            UnitVisual(scale: 2.8, skin: rgb(0x4E3A5E), armor: rgb(0x2A1E36), legs: rgb(0x3A2A48), head: .alien, weapon: .claws, bulk: 1.5, glow: float3(0.9, 0.3, 1.0)))
        add("Flying Saucer", .aliens, .flying, "Hovers above, raining plasma.", count: 3,
            UnitStats(hp: 1100, damage: 55, armor: 0.4, range: 60, cooldown: 2.2, speed: 9, radius: 2.4, mass: 20, splash: 3.2, knockback: 3, projectile: .plasma, projectileSpeed: 45, spread: 0.04, minRange: 3, flyHeight: 16, attackAltitude: 6),
            UnitVisual(armor: rgb(0x9AA4B0), body: .saucer, glow: alienGreen))

        // BEASTS
        add("Minotaur", .beasts, .melee, "Bull-headed brute with a great axe.", count: 15,
            UnitStats(hp: 520, damage: 42, armor: 0.25, range: 1.9, cooldown: 1.1, speed: 4.2, radius: 0.75, mass: 6, chargeBonus: 1.8, splash: 1.5, knockback: 3),
            UnitVisual(scale: 1.55, skin: rgb(0x6A4630), armor: rgb(0x5A5048), legs: rgb(0x4A3020), head: .bull, weapon: .axe, bulk: 1.35))
        add("Cyclops", .beasts, .giant, "One eye, one giant club.", count: 4,
            UnitStats(hp: 2100, damage: 70, armor: 0.25, range: 2.6, cooldown: 1.8, speed: 3.6, radius: 1.5, mass: 35, splash: 2.8, knockback: 7),
            UnitVisual(scale: 3.3, skin: rgb(0xC9A27E), legs: rgb(0x6B4A2E), head: .cyclops, weapon: .club, bulk: 1.4))
        add("Frost Giant", .beasts, .giant, "Hurls boulders, then crushes what's left.", count: 3,
            UnitStats(hp: 1800, damage: 70, armor: 0.3, range: 60, cooldown: 4.5, speed: 3.0, radius: 1.4, mass: 32, splash: 3.5, knockback: 4, projectile: .boulder, projectileSpeed: 34, spread: 0.06, minRange: 5),
            UnitVisual(scale: 3.0, skin: rgb(0x9CB8D0), armor: rgb(0x6A7E96), legs: rgb(0x5A6E86), head: .horned, weapon: .none, bulk: 1.3, armored: true))
        add("Wyvern", .beasts, .flying, "Swooping winged predator.", count: 8,
            UnitStats(hp: 450, damage: 32, armor: 0.2, range: 2.2, cooldown: 1.0, speed: 10, radius: 1.3, mass: 8, splash: 1.5, knockback: 3, flyHeight: 11, attackAltitude: 2.5),
            UnitVisual(scale: 0.6, skin: rgb(0x4E6A3A), armor: rgb(0x8A6A3A), body: .dragon))
        add("Dragon", .beasts, .flying, "Breathes fire from the sky.", count: 2,
            UnitStats(hp: 3800, damage: 70, armor: 0.45, range: 30, cooldown: 1.5, speed: 12, radius: 2.6, mass: 40, splash: 4.5, knockback: 4, projectile: .fireball, projectileSpeed: 34, spread: 0.03, minRange: 3, flyHeight: 22, attackAltitude: 5),
            UnitVisual(skin: rgb(0x9A2A22), armor: rgb(0xD08A3A), body: .dragon, glow: float3(1.0, 0.6, 0.15)))

        return list
    }
}
