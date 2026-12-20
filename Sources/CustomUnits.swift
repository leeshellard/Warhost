import Foundation
import simd

/// A soldier designed in the unit maker. Saved between launches.
struct CustomUnitSpec: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = "My Soldier"
    var body = "Soldier"
    var weapon = "Sword"
    var head = "Helmet"
    var shield = "None"
    var armorColor: [Float] = [0.55, 0.58, 0.62]
    var skinColor: [Float] = [0.88, 0.69, 0.54]
    var size: Float = 1
    var heavyArmour = false
    var cape = false
    var hp: Float = 120
    var damage: Float = 16
    var armour: Float = 0.2          // 0...0.8, fraction of damage ignored
    var speed: Float = 3.4
    var attacksPerSecond: Float = 1
    var range: Float = 55            // only used by ranged weapons
    var count = 60
}

enum CustomOptions {
    struct Body { let name: String; let mount: MountKind; let riderless: Bool }
    static let bodies: [Body] = [
        Body(name: "Soldier", mount: .none, riderless: false),
        Body(name: "Horse rider", mount: .horse, riderless: false),
        Body(name: "Wolf rider", mount: .wolf, riderless: false),
        Body(name: "Elephant rider", mount: .elephant, riderless: false),
        Body(name: "Raptor", mount: .raptor, riderless: true),
        Body(name: "T-Rex", mount: .trex, riderless: true),
        Body(name: "Triceratops", mount: .triceratops, riderless: true),
    ]
    static let weapons: [(String, WeaponKind)] = [
        ("Sword", .sword), ("Katana", .katana), ("Cutlass", .cutlass), ("Axe", .axe), ("Hammer", .hammer),
        ("Club", .club), ("Spear", .spear), ("Pike", .pike), ("Lance", .lance), ("Scythe", .scythe),
        ("Claws", .claws), ("Energy blades", .blades), ("Chainsword", .chainsword), ("Fists", .none),
        ("Bow", .bow), ("Crossbow", .crossbow), ("Sling", .sling), ("Musket", .musket), ("Pistol", .pistol),
        ("Rifle", .rifle), ("Machine gun", .heavyGun), ("Bolter", .bolter), ("Rocket launcher", .rocketLauncher),
        ("Laser gun", .laserGun), ("Plasma gun", .plasmaGun), ("Magic staff", .staff), ("Bombs", .bomb),
    ]
    static let heads: [(String, HeadKind)] = [
        ("Bare", .bare), ("Cap", .cap), ("Helmet", .helmet), ("Great helm", .greatHelm), ("Horned helm", .horned),
        ("Plumed helm", .plumed), ("Hood", .hood), ("Wizard hat", .wizardHat), ("Crown", .crown), ("Tricorn", .tricorn),
        ("Bearskin", .bearskin), ("Combat helmet", .combatHelmet), ("Kabuto", .kabuto), ("Straw hat", .jingasa),
        ("Bandana", .bandana), ("Power helmet", .spaceHelm), ("Robot", .robot), ("Alien", .alien), ("Skull", .skull),
        ("Cyclops", .cyclops), ("Bull", .bull),
    ]
    static let shields: [(String, ShieldKind)] = [("None", .none), ("Round", .round), ("Kite", .kite), ("Tower", .tower)]

    /// Projectile, default range and extras that come with each ranged weapon.
    static func ranged(_ w: WeaponKind) -> (ProjectileKind, Float, Float, Float)? {   // kind, speed, splash, spread
        switch w {
        case .bow: return (.arrow, 40, 0, 0.05)
        case .crossbow: return (.bolt, 50, 0, 0.04)
        case .sling: return (.stone, 35, 0, 0.06)
        case .musket: return (.bullet, 120, 0, 0.06)
        case .pistol: return (.bullet, 110, 0, 0.07)
        case .rifle: return (.bullet, 160, 0, 0.025)
        case .heavyGun: return (.bullet, 150, 0, 0.06)
        case .bolter: return (.bullet, 120, 0.6, 0.04)
        case .rocketLauncher: return (.rocket, 55, 2.5, 0.03)
        case .laserGun: return (.laser, 120, 0, 0.05)
        case .plasmaGun: return (.plasma, 45, 2.6, 0.04)
        case .staff: return (.magic, 30, 2.0, 0.05)
        case .bomb: return (.bomb, 20, 2.6, 0.08)
        default: return nil
        }
    }

    static func glow(_ w: WeaponKind) -> float3 {
        switch w {
        case .staff: return float3(0.7, 0.4, 1.0)
        case .laserGun: return float3(1.0, 0.25, 0.2)
        case .plasmaGun, .blades: return float3(0.3, 0.85, 1.0)
        default: return float3(0, 0, 0)
        }
    }

    static func isRanged(_ name: String) -> Bool {
        guard let w = weapons.first(where: { $0.0 == name })?.1 else { return false }
        return ranged(w) != nil
    }
}

extension CustomUnitSpec {
    func makeType(id: Int) -> UnitType {
        let body = CustomOptions.bodies.first(where: { $0.name == self.body }) ?? CustomOptions.bodies[0]
        let w = CustomOptions.weapons.first(where: { $0.0 == weapon })?.1 ?? .sword
        let h = CustomOptions.heads.first(where: { $0.0 == head })?.1 ?? .helmet
        let sh = CustomOptions.shields.first(where: { $0.0 == shield })?.1 ?? .none
        let s = max(0.5, min(size, 4))

        var st = UnitStats(hp: hp, damage: damage)
        st.armor = max(0, min(armour, 0.8))
        st.speed = speed
        st.cooldown = 1 / max(attacksPerSecond, 0.1)
        st.mass = s * s * s
        st.radius = 0.45 * s

        var role: Role = .melee
        switch w {
        case .spear: st.range = 2.2; st.bonusVsMounted = 2
        case .pike: st.range = 3.2; st.bonusVsMounted = 2.5
        case .lance: st.range = 1.8; st.chargeBonus = 2.5
        default: st.range = 1.3 + 0.3 * (s - 1)
        }
        if let r = CustomOptions.ranged(w) {
            role = w == .staff ? .caster : .ranged
            st.projectile = r.0; st.projectileSpeed = r.1; st.splash = r.2; st.spread = r.3
            st.range = max(8, range)
            st.minRange = r.2 > 0 ? 3 : 1
            if r.2 > 0 { st.knockback = 2 }
        }
        if body.mount != .none {
            if !body.riderless { role = role == .melee ? .cavalry : role }
            switch body.mount {
            case .horse: st.radius = 0.85 * s; st.mass = 5 * s * s * s; if st.chargeBonus < 2 { st.chargeBonus = 2 }; st.knockback = max(st.knockback, 2)
            case .wolf: st.radius = 0.7 * s; st.mass = 3 * s * s * s; st.chargeBonus = max(st.chargeBonus, 1.6)
            case .elephant: st.radius = 1.8 * s; st.mass = 40 * s * s * s; st.splash = max(st.splash, 2); st.knockback = 5
            case .raptor: st.radius = 0.55 * s; st.mass = 1.6 * s * s * s; st.chargeBonus = max(st.chargeBonus, 1.6)
            case .trex: st.radius = 0.7 * s; st.mass = 2 * s * s * s; st.splash = max(st.splash, 1.0 * s); st.knockback = 3
            case .triceratops: st.radius = 1.15 * s; st.mass = 12 * s * s * s; st.chargeBonus = 2.5; st.knockback = 5
            default: break
            }
        }
        if s >= 2 {
            role = st.projectile == nil ? .giant : role
            st.splash = max(st.splash, 0.8 * s)
            st.knockback = max(st.knockback, 1.5 * s)
        }

        var v = UnitVisual()
        v.scale = s
        v.skin = float3(skinColor.count == 3 ? skinColor : [0.88, 0.69, 0.54])
        v.armor = float3(armorColor.count == 3 ? armorColor : [0.55, 0.58, 0.62])
        v.legs = v.armor * 0.6
        v.head = h
        v.weapon = w
        v.shield = sh
        v.mount = body.mount
        v.riderless = body.riderless
        if body.riderless { v.mountColor = v.skin }
        v.armored = heavyArmour
        v.cape = cape
        v.bulk = heavyArmour ? 1.15 : 1
        v.glow = CustomOptions.glow(w)
        if h == .robot && v.glow == float3(0, 0, 0) { v.glow = float3(1, 0.25, 0.2) }

        let blurb = "\(body.name) · \(weapon)" + (heavyArmour ? " · heavy armour" : "")
        return UnitType(id: id, name: name.isEmpty ? "Custom unit" : name, faction: .custom, role: role,
                        blurb: blurb, stats: st, visual: v, defaultCount: max(1, count))
    }
}

enum CustomStore {
    private static let key = "customUnits.v1"
    static func load() -> [CustomUnitSpec] {
        guard let d = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([CustomUnitSpec].self, from: d) else { return [] }
        return list
    }
    static func save(_ list: [CustomUnitSpec]) {
        if let d = try? JSONEncoder().encode(list) { UserDefaults.standard.set(d, forKey: key) }
    }
}
