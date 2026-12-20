import Foundation
import simd

/// GPU vertex: must match `MeshVertex` in Shaders.metal.
struct MeshVertex {
    var posPart: float4      // xyz position, w = animation part id
    var normalTint: float4   // xyz normal, w = team tint amount (0...1)
    var color: float4        // rgb (sRGB), a = emissive strength
    var pivot: float4        // xyz pivot for the part's rotation, w = material
    var bend: float4         // xyz pivot of the secondary joint (knee / elbow), w = joint type (0 none, 1 knee, 2 elbow)
    var misc: float4         // x = baked ambient occlusion, y = variant group (1 = beard, 2 = long hair)
}

enum Part: Float {
    case body = 0, leftLeg = 1, rightLeg = 2, rightArm = 3, leftArm = 4, mountFront = 5, mountBack = 6, head = 7, siegeArm = 8, leftWing = 9, rightWing = 10, rotor = 11
}

enum Material: Float {
    case auto = -1, matte = 0, skin = 1, metal = 2, cloth = 3, leather = 4, hair = 5, wood = 6
}

/// Collects triangles for one mesh. Boxes are faceted; spheres and cylinders are smooth-shaded.
struct MeshBuilder {
    var verts: [MeshVertex] = []
    var part: Part = .body
    var pivot = float3(0, 0, 0)
    var tint: Float = 0
    var emissive: Float = 0
    var material: Material = .auto
    var bendPivot = float3(0, 0, 0)
    var bendType: Float = 0
    var variant: Float = 0
    var autoMetal = false
    var xform = matrix_identity_float4x4
    var hasXform = false

    private func resolveMaterial(_ color: float3) -> Float {
        if emissive > 0 { return Material.matte.rawValue }
        if tint > 0.5 { return Material.cloth.rawValue }
        if material != .auto { return material.rawValue }
        if autoMetal {
            let mx = max(color.x, max(color.y, color.z)), mn = min(color.x, min(color.y, color.z))
            if mx - mn < 0.1 && mx > 0.12 && mx < 0.95 { return Material.metal.rawValue }
        }
        return Material.matte.rawValue
    }

    mutating func tri(_ a: float3, _ b: float3, _ c: float3, _ color: float3, normals: (float3, float3, float3)? = nil) {
        var n = simd_cross(b - a, c - a)
        let l = simd_length(n)
        if l < 1e-10 { return }
        n /= l
        var pts = [a, b, c]
        var ns = [n, n, n]
        if let sn = normals {
            ns = [sn.0, sn.1, sn.2]
            // keep winding consistent with the supplied normals
            if simd_dot(n, sn.0 + sn.1 + sn.2) < 0 { pts = [a, c, b]; ns = [sn.0, sn.2, sn.1] }
        }
        let mat = resolveMaterial(color)
        if hasXform {
            pts = pts.map { xform.transformPoint($0) }
            ns = ns.map { simd_normalize(xform.transformDir($0)) }
        }
        for k in 0..<3 {
            let p = pts[k], nn = ns[k]
            verts.append(MeshVertex(posPart: float4(p.x, p.y, p.z, part.rawValue),
                                    normalTint: float4(nn.x, nn.y, nn.z, tint),
                                    color: float4(color.x, color.y, color.z, emissive),
                                    pivot: float4(pivot.x, pivot.y, pivot.z, mat),
                                    bend: float4(bendPivot.x, bendPivot.y, bendPivot.z, bendType),
                                    misc: float4(1, variant, 0, 0)))
        }
    }

    mutating func quad(_ a: float3, _ b: float3, _ c: float3, _ d: float3, _ color: float3) {
        tri(a, b, c, color)
        tri(a, c, d, color)
    }

    /// Box given by a transform applied to the unit cube [-0.5, 0.5]^3.
    /// When true, builders make a cheaper version for distant soldiers:
    /// half the segments on round shapes and no tiny details (eyes, brows, buckles).
    static var lod: Bool { lodLevel > 0 }
    /// 0 = full detail, 1 = mid-distance, 2 = far away (very cheap).
    static var lodLevel = 0

    mutating func box(_ m: float4x4, _ color: float3) {
        if MeshBuilder.lod {
            let ext = max(simd_length(float3(m.columns.0.x, m.columns.0.y, m.columns.0.z)),
                          max(simd_length(float3(m.columns.1.x, m.columns.1.y, m.columns.1.z)),
                              simd_length(float3(m.columns.2.x, m.columns.2.y, m.columns.2.z))))
            if ext < (MeshBuilder.lodLevel >= 2 ? 0.09 : 0.05) { return }
        }
        let p = [float3(-0.5, -0.5, -0.5), float3(0.5, -0.5, -0.5), float3(0.5, 0.5, -0.5), float3(-0.5, 0.5, -0.5),
                 float3(-0.5, -0.5, 0.5), float3(0.5, -0.5, 0.5), float3(0.5, 0.5, 0.5), float3(-0.5, 0.5, 0.5)].map { m.transformPoint($0) }
        quad(p[4], p[5], p[6], p[7], color) // +z
        quad(p[1], p[0], p[3], p[2], color) // -z
        quad(p[5], p[1], p[2], p[6], color) // +x
        quad(p[0], p[4], p[7], p[3], color) // -x
        quad(p[7], p[6], p[2], p[3], color) // +y
        quad(p[0], p[1], p[5], p[4], color) // -y
    }

    mutating func box(center c: float3, size s: float3, _ color: float3) {
        box(translation(c) * scaling(s), color)
    }

    mutating func boxMinMax(_ lo: float3, _ hi: float3, _ color: float3) {
        box(center: (lo + hi) * 0.5, size: hi - lo, color)
    }

    /// Smooth tapered cylinder (or cone) between two points. `squash` flattens the cross-section along `u`.
    mutating func cylinder(from a: float3, to b: float3, r0: Float, r1: Float, segments segIn: Int = 7, _ color: float3, caps: Bool = true, squash: Float = 1, flat: Bool = false) {
        let axis = b - a
        let len = simd_length(axis)
        if len < 1e-6 { return }
        var segments = segIn
        if MeshBuilder.lod {
            if MeshBuilder.lodLevel >= 2 {
                if max(r0, r1) < 0.05 && len < 0.35 { return }
                segments = max(3, segIn / 3)
            } else {
                if max(r0, r1) < 0.03 && len < 0.15 { return }
                segments = max(4, (segIn + 1) / 2)
            }
        }
        let d = axis / len
        let helper = abs(d.y) < 0.95 ? float3(0, 1, 0) : float3(1, 0, 0)
        let u = simd_normalize(simd_cross(d, helper))
        let v = simd_cross(d, u)
        var ringA: [float3] = [], ringB: [float3] = [], norms: [float3] = []
        for i in 0..<segments {
            let t = Float(i) / Float(segments) * 2 * .pi
            let dir = u * (cosf(t) * squash) + v * sinf(t)
            ringA.append(a + dir * r0)
            ringB.append(b + dir * r1)
            let nd = simd_normalize(u * (cosf(t) / squash) + v * sinf(t))
            norms.append(simd_normalize(nd + d * ((r0 - r1) / len)))
        }
        for i in 0..<segments {
            let j = (i + 1) % segments
            let nrm: (float3, float3, float3)? = flat ? nil : (norms[i], norms[j], norms[j])
            if r1 < 1e-5 {
                tri(ringA[i], ringA[j], b, color, normals: flat ? nil : (norms[i], norms[j], d))
            } else {
                tri(ringA[i], ringA[j], ringB[j], color, normals: nrm)
                tri(ringA[i], ringB[j], ringB[i], color, normals: flat ? nil : (norms[i], norms[j], norms[i]))
            }
        }
        if caps {
            for i in 1..<(segments - 1) {
                tri(ringA[0], ringA[i + 1], ringA[i], color)
                if r1 >= 1e-5 { tri(ringB[0], ringB[i], ringB[i + 1], color) }
            }
        }
    }

    mutating func cone(from a: float3, to b: float3, radius: Float, segments: Int = 7, _ color: float3) {
        cylinder(from: a, to: b, r0: radius, r1: 0, segments: segments, color)
    }

    /// Smooth capsule-ish limb: tapered cylinder with rounded ends.
    mutating func limb(from a: float3, to b: float3, r0: Float, r1: Float, _ color: float3, segments: Int = 9) {
        if MeshBuilder.lod {
            cylinder(from: a, to: b, r0: r0, r1: r1, segments: segments, color, caps: true)
            return
        }
        cylinder(from: a, to: b, r0: r0, r1: r1, segments: segments, color, caps: false)
        sphere(center: a, radius: float3(r0, r0, r0), rings: 4, segments: segments, color)
        sphere(center: b, radius: float3(r1, r1, r1), rings: 4, segments: segments, color)
    }

    /// Smooth ellipsoid.
    mutating func sphere(center c: float3, radius r: float3, rings ringsIn: Int = 4, segments segIn: Int = 7, _ color: float3, flat: Bool = false) {
        var rings = ringsIn, segments = segIn
        if MeshBuilder.lod {
            if MeshBuilder.lodLevel >= 2 {
                if max(r.x, max(r.y, r.z)) < 0.07 { return }
                rings = 2
                segments = max(4, segIn / 3)
            } else {
                if max(r.x, max(r.y, r.z)) < 0.03 { return }
                rings = max(2, (ringsIn + 1) / 2)
                segments = max(4, (segIn + 1) / 2)
            }
        }
        func pt(_ i: Int, _ j: Int) -> float3 {
            let th = Float(i) / Float(rings) * .pi
            let ph = Float(j) / Float(segments) * 2 * .pi
            return c + float3(sinf(th) * cosf(ph) * r.x, cosf(th) * r.y, sinf(th) * sinf(ph) * r.z)
        }
        func nm(_ p: float3) -> float3 {
            let q = (p - c) / (r * r)
            return simd_normalize(q)
        }
        for i in 0..<rings {
            for j in 0..<segments {
                let a = pt(i, j), b = pt(i, j + 1), cc = pt(i + 1, j + 1), d = pt(i + 1, j)
                if i == 0 { tri(a, cc, d, color, normals: flat ? nil : (nm(a), nm(cc), nm(d))) }
                else if i == rings - 1 { tri(a, b, d, color, normals: flat ? nil : (nm(a), nm(b), nm(d))) }
                else {
                    tri(a, b, cc, color, normals: flat ? nil : (nm(a), nm(b), nm(cc)))
                    tri(a, cc, d, color, normals: flat ? nil : (nm(a), nm(cc), nm(d)))
                }
            }
        }
    }

    mutating func scaleAll(_ s: Float) {
        for i in 0..<verts.count {
            verts[i].posPart.x *= s; verts[i].posPart.y *= s; verts[i].posPart.z *= s
            verts[i].pivot.x *= s; verts[i].pivot.y *= s; verts[i].pivot.z *= s
            verts[i].bend.x *= s; verts[i].bend.y *= s; verts[i].bend.z *= s
        }
    }

    /// Bake a simple height-based ambient occlusion term (feet and undersides darker).
    mutating func bakeOcclusion() {
        guard !verts.isEmpty else { return }
        var lo = Float.greatestFiniteMagnitude, hi = -Float.greatestFiniteMagnitude
        for v in verts { lo = min(lo, v.posPart.y); hi = max(hi, v.posPart.y) }
        let span = max(hi - lo, 0.01)
        for i in 0..<verts.count {
            let h = (verts[i].posPart.y - lo) / span
            var ao = 0.55 + 0.45 * smoothstepf(0, 0.45, h)
            // downward-facing surfaces sit in shadow
            ao *= 0.8 + 0.2 * (verts[i].normalTint.y * 0.5 + 0.5)
            verts[i].misc.x = ao
        }
    }

    mutating func with(part p: Part, pivot pv: float3, _ body: (inout MeshBuilder) -> Void) {
        let op = part, opv = pivot
        part = p; pivot = pv
        body(&self)
        part = op; pivot = opv
    }

    mutating func joint(_ type: Float, at pv: float3, _ body: (inout MeshBuilder) -> Void) {
        let ot = bendType, op = bendPivot
        bendType = type; bendPivot = pv
        body(&self)
        bendType = ot; bendPivot = op
    }

    /// Pre-rotate geometry about the x axis through `point` (used to cancel the arm's ready pose).
    mutating func rotated(_ angle: Float, about point: float3, _ body: (inout MeshBuilder) -> Void) {
        let ox = xform, oh = hasXform
        xform = xform * translation(point) * rotationX(angle) * translation(-point)
        hasXform = true
        body(&self)
        xform = ox; hasXform = oh
    }

    mutating func mat(_ m: Material, _ body: (inout MeshBuilder) -> Void) {
        let o = material
        material = m
        body(&self)
        material = o
    }

    mutating func variantGroup(_ g: Float, _ body: (inout MeshBuilder) -> Void) {
        let o = variant
        variant = g
        body(&self)
        variant = o
    }

    mutating func tinted(_ amount: Float = 1, _ body: (inout MeshBuilder) -> Void) {
        let o = tint
        tint = amount
        body(&self)
        tint = o
    }

    mutating func glowing(_ amount: Float, _ body: (inout MeshBuilder) -> Void) {
        let o = emissive
        emissive = amount
        body(&self)
        emissive = o
    }
}

// MARK: - Unit meshes

enum UnitMeshFactory {
    static let teamPlaceholder = float3(1, 1, 1)

    static func build(_ t: UnitType) -> [MeshVertex] {
        var b = MeshBuilder()
        let v = t.visual
        b.autoMetal = [.cannon, .tank, .helicopter, .drone, .saucer].contains(v.body)
        switch v.body {
        case .cannon: buildCannon(&b, v)
        case .catapult: buildCatapult(&b, v)
        case .tank: buildTank(&b, v)
        case .dragon: buildDragon(&b, v)
        case .saucer: buildSaucer(&b, v)
        case .helicopter: buildHelicopter(&b, v)
        case .drone: buildDrone(&b, v)
        case .humanoid:
            if v.riderless {
                switch v.mount {
                case .triceratops: buildTriceratops(&b, v)
                case .trex: buildTheropod(&b, v, rex: true)
                default: buildTheropod(&b, v, rex: false)
                }
            }
            else if t.name == "Treant" { buildTreant(&b, v) }
            else if t.name == "Stone Golem" { buildGolem(&b, v) }
            else {
                var riderLift: Float = 0
                switch v.mount {
                case .none: break
                case .horse: buildHorse(&b, v, armored: v.armored); riderLift = 0.85
                case .wolf: buildWolf(&b, v); riderLift = 0.55
                case .elephant: buildElephant(&b, v); riderLift = 2.6
                case .raptor, .trex, .triceratops: buildTheropod(&b, v, rex: false); riderLift = 0.8
                }
                buildHumanoid(&b, v, lift: riderLift, mounted: v.mount != .none)
            }
        }
        b.bakeOcclusion()
        b.scaleAll(v.scale)
        return b.verts
    }

    // A humanoid with feet at y = lift, facing +z. Jointed limbs: hip/knee, shoulder/elbow.
    static func buildHumanoid(_ b: inout MeshBuilder, _ v: UnitVisual, lift: Float, mounted: Bool) {
        let bulk = v.bulk
        let L = lift
        let skeletal = v.head == .skull
        let synthetic = v.head == .robot
        let alienHead = v.head == .alien
        let human = !skeletal && !synthetic && !alienHead
        let hipY = L + 0.92, shoulderY = L + 1.45
        let torsoW: Float = 0.42 * bulk
        let shoulderX = torsoW * 0.5 + 0.05
        let headY = shoulderY + 0.2
        let legR: Float = skeletal ? 0.04 : (synthetic ? 0.075 : 0.082) * (0.8 + bulk * 0.2)
        let armR: Float = skeletal ? 0.035 : 0.058 * (0.8 + bulk * 0.2)
        let sat = max(v.legs.x, max(v.legs.y, v.legs.z)) - min(v.legs.x, min(v.legs.y, v.legs.z))
        let legMat: Material = synthetic ? .metal : (skeletal ? .matte : ((v.armored && sat < 0.1) ? .metal : .cloth))
        let skinMat: Material = synthetic ? .metal : (skeletal ? .matte : .skin)
        let bootColor = rgb(0x2E241B)

        // ---- legs
        if mounted {
            for side in [Float(-1), 1] {
                let hip = float3(side * 0.13, L + 0.95, -0.02)
                let knee = float3(side * 0.3, L + 0.72, 0.28)
                let ankle = float3(side * 0.31, L + 0.32, 0.12)
                b.mat(legMat) { m in
                    m.limb(from: hip, to: knee, r0: legR * 1.05, r1: legR * 0.8, v.legs)
                    m.limb(from: knee, to: ankle, r0: legR * 0.8, r1: legR * 0.6, v.legs)
                }
                b.mat(.leather) { m in m.sphere(center: ankle + float3(0, -0.03, 0.06), radius: float3(0.055, 0.055, 0.12), rings: 4, segments: 8, bootColor) }
            }
        } else {
            for side in [Float(-1), 1] {
                let part: Part = side < 0 ? .leftLeg : .rightLeg
                let hip = float3(side * 0.1 * bulk, hipY, 0)
                let knee = float3(side * 0.1 * bulk, L + 0.49, 0.02)
                let ankle = float3(side * 0.1 * bulk, L + 0.1, -0.01)
                b.with(part: part, pivot: hip) { m in
                    m.mat(legMat) { mm in mm.limb(from: hip + float3(0, -0.03, 0), to: knee, r0: legR, r1: legR * 0.75, v.legs) }
                    if v.armored && !skeletal {
                        m.mat(.metal) { mm in mm.sphere(center: knee + float3(0, 0, 0.04), radius: float3(0.055, 0.06, 0.05), rings: 3, segments: 7, v.armor) }
                    }
                    m.joint(1, at: knee) { mm in
                        mm.mat(legMat) { k in k.limb(from: knee, to: ankle + float3(0, 0.08, 0), r0: legR * 0.75, r1: legR * 0.55, v.legs) }
                        if skeletal {
                            mm.mat(.matte) { k in k.sphere(center: ankle + float3(0, -0.04, 0.05), radius: float3(0.04, 0.03, 0.09), rings: 3, segments: 6, v.skin) }
                        } else {
                            mm.mat(.leather) { k in
                                k.cylinder(from: ankle + float3(0, -0.06, 0), to: ankle + float3(0, 0.2, 0), r0: legR * 0.72, r1: legR * 0.7, segments: 9, bootColor, caps: false)
                                k.sphere(center: ankle + float3(0, -0.04, 0.05), radius: float3(0.058, 0.05, 0.125), rings: 4, segments: 9, bootColor)
                            }
                        }
                    }
                }
            }
        }

        // ---- pelvis + torso
        if skeletal {
            b.mat(.matte) { m in
                m.sphere(center: float3(0, hipY, 0), radius: float3(0.14, 0.07, 0.08), rings: 4, segments: 8, v.skin)
                m.cylinder(from: float3(0, hipY, -0.02), to: float3(0, shoulderY, -0.02), r0: 0.03, r1: 0.03, segments: 6, v.skin)
                for i in 0..<4 {
                    let y = hipY + 0.22 + Float(i) * 0.075
                    m.cylinder(from: float3(0, y, 0.02), to: float3(0, y + 0.02, 0.02), r0: 0.12 - Float(i) * 0.005, r1: 0.13 - Float(i) * 0.005, segments: 10, v.skin, caps: false, squash: 0.6)
                }
                m.sphere(center: float3(0, shoulderY - 0.02, 0), radius: float3(0.2, 0.04, 0.06), rings: 3, segments: 8, v.skin)
            }
            b.tinted { m in m.mat(.cloth) { mm in mm.cylinder(from: float3(0, hipY + 0.08, 0), to: float3(0, hipY - 0.2, 0), r0: 0.13, r1: 0.17, segments: 10, float3(0.85, 0.85, 0.85), caps: false, squash: 0.8) } }
        } else {
            b.mat(legMat) { m in m.sphere(center: float3(0, hipY, 0), radius: float3(0.165 * bulk, 0.11, 0.12 * bulk), rings: 5, segments: 10, v.legs) }
            b.tinted { m in
                m.mat(.cloth) { mm in
                    mm.cylinder(from: float3(0, hipY - 0.02, 0), to: float3(0, shoulderY - 0.06, 0), r0: 0.155 * bulk, r1: 0.2 * bulk, segments: 12, float3(1, 1, 1), caps: false, squash: 0.68)
                    mm.sphere(center: float3(0, shoulderY - 0.06, 0), radius: float3(0.215 * bulk, 0.085, 0.14 * bulk), rings: 5, segments: 12, float3(1, 1, 1))
                    // tunic skirt
                    mm.cylinder(from: float3(0, hipY + 0.06, 0), to: float3(0, hipY - 0.24, 0), r0: 0.165 * bulk, r1: 0.2 * bulk, segments: 12, float3(0.9, 0.9, 0.9), caps: false, squash: 0.8)
                }
            }
            if v.armored {
                b.mat(.metal) { m in
                    m.cylinder(from: float3(0, hipY + 0.1, 0), to: float3(0, shoulderY - 0.1, 0), r0: 0.168 * bulk, r1: 0.212 * bulk, segments: 12, v.armor, caps: false, squash: 0.72)
                    m.sphere(center: float3(0, shoulderY - 0.1, 0.0), radius: float3(0.213 * bulk, 0.07, 0.153 * bulk), rings: 4, segments: 12, v.armor)
                    // pauldrons
                    m.sphere(center: float3(-shoulderX, shoulderY - 0.03, 0), radius: float3(0.1, 0.075, 0.11), rings: 4, segments: 9, v.armor)
                    m.sphere(center: float3(shoulderX, shoulderY - 0.03, 0), radius: float3(0.1, 0.075, 0.11), rings: 4, segments: 9, v.armor)
                }
                if !synthetic {
                    b.tinted { m in
                        m.mat(.cloth) { mm in
                            mm.box(center: float3(0, hipY + 0.02, 0.16 * bulk), size: float3(torsoW * 0.55, 0.62, 0.015), float3(1, 1, 1))
                            mm.box(center: float3(0, hipY + 0.02, -0.155 * bulk), size: float3(torsoW * 0.55, 0.62, 0.015), float3(1, 1, 1))
                        }
                    }
                }
            }
            b.mat(.leather) { m in
                m.cylinder(from: float3(0, hipY + 0.02, 0), to: float3(0, hipY + 0.08, 0), r0: 0.172 * bulk, r1: 0.172 * bulk, segments: 12, rgb(0x3B2A1C), caps: false, squash: 0.74)
                m.box(center: float3(0, hipY + 0.05, 0.13 * bulk), size: float3(0.06, 0.05, 0.02), rgb(0xB09040))
            }
        }
        if v.cape {
            b.tinted(0.8) { m in
                m.mat(.cloth) { mm in
                    mm.cylinder(from: float3(0, shoulderY - 0.02, -0.06), to: float3(0, L + 0.25, -0.2), r0: 0.2 * bulk, r1: 0.3 * bulk, segments: 10, float3(0.7, 0.7, 0.7), caps: false, squash: 0.35)
                }
            }
        }

        // ---- neck + head
        b.mat(skinMat) { m in
            m.cylinder(from: float3(0, shoulderY - 0.04, 0), to: float3(0, headY - 0.06, 0.01), r0: 0.06, r1: 0.052, segments: 8, v.skin, caps: false)
            m.sphere(center: float3(0, headY, 0.01), radius: float3(0.102, 0.122, 0.114), rings: 7, segments: 12, v.skin)
            m.sphere(center: float3(0, headY - 0.06, 0.04), radius: float3(0.08, 0.06, 0.08), rings: 4, segments: 10, v.skin) // jaw
        }
        if human {
            b.mat(.skin) { m in
                m.cylinder(from: float3(0, headY + 0.01, 0.105), to: float3(0, headY - 0.04, 0.142), r0: 0.018, r1: 0.022, segments: 6, v.skin * 0.95) // nose
                m.sphere(center: float3(-0.1, headY, 0.0), radius: float3(0.02, 0.035, 0.025), rings: 3, segments: 6, v.skin * 0.92)
                m.sphere(center: float3(0.1, headY, 0.0), radius: float3(0.02, 0.035, 0.025), rings: 3, segments: 6, v.skin * 0.92)
            }
            b.mat(.matte) { m in
                m.sphere(center: float3(-0.037, headY + 0.02, 0.098), radius: float3(0.016, 0.011, 0.01), rings: 3, segments: 6, rgb(0x1E1612))
                m.sphere(center: float3(0.037, headY + 0.02, 0.098), radius: float3(0.016, 0.011, 0.01), rings: 3, segments: 6, rgb(0x1E1612))
                m.box(center: float3(0, headY - 0.065, 0.112), size: float3(0.045, 0.008, 0.01), v.skin * 0.6) // mouth
            }
            b.mat(.hair) { m in
                m.box(center: float3(-0.038, headY + 0.045, 0.1), size: float3(0.04, 0.01, 0.015), rgb(0x3A2A1C))
                m.box(center: float3(0.038, headY + 0.045, 0.1), size: float3(0.04, 0.01, 0.015), rgb(0x3A2A1C))
                // hair cap (hidden by most helmets)
                m.sphere(center: float3(0, headY + 0.03, -0.012), radius: float3(0.108, 0.11, 0.115), rings: 5, segments: 12, rgb(0x3A2A1C))
                m.variantGroup(1) { vv in
                    vv.sphere(center: float3(0, headY - 0.07, 0.055), radius: float3(0.085, 0.07, 0.07), rings: 4, segments: 10, rgb(0x3A2A1C))
                }
                m.variantGroup(2) { vv in
                    vv.cylinder(from: float3(0, headY + 0.02, -0.06), to: float3(0, headY - 0.2, -0.09), r0: 0.09, r1: 0.07, segments: 8, rgb(0x3A2A1C))
                }
            }
        } else if skeletal {
            b.mat(.matte) { m in
                m.sphere(center: float3(-0.04, headY + 0.015, 0.09), radius: float3(0.032, 0.03, 0.03), rings: 3, segments: 6, rgb(0x14100C))
                m.sphere(center: float3(0.04, headY + 0.015, 0.09), radius: float3(0.032, 0.03, 0.03), rings: 3, segments: 6, rgb(0x14100C))
                m.box(center: float3(0, headY - 0.07, 0.105), size: float3(0.07, 0.02, 0.02), rgb(0x2A2420))
            }
            if v.glow != float3(0, 0, 0) {
                b.glowing(3) { m in
                    m.sphere(center: float3(-0.04, headY + 0.015, 0.105), radius: float3(0.014, 0.014, 0.01), rings: 3, segments: 5, v.glow)
                    m.sphere(center: float3(0.04, headY + 0.015, 0.105), radius: float3(0.014, 0.014, 0.01), rings: 3, segments: 5, v.glow)
                }
            }
        }
        let metalHeads: [HeadKind] = [.helmet, .greatHelm, .horned, .plumed, .combatHelmet, .robot, .crown]
        b.mat(metalHeads.contains(v.head) ? .metal : .cloth) { m in buildHeadgear(&m, v, headY: headY) }

        // ---- arms
        let sleeve = v.armored ? v.armor : v.skin
        let sleeveMat: Material = v.armored ? .metal : skinMat
        for side in [Float(-1), 1] {
            let part: Part = side < 0 ? .leftArm : .rightArm
            let shoulder = float3(side * shoulderX, shoulderY - 0.05, 0)
            let elbow = float3(side * (shoulderX + 0.01), shoulderY - 0.31, -0.01)
            let wrist = float3(side * shoulderX, shoulderY - 0.55, 0.03)
            let hand = float3(side * shoulderX, shoulderY - 0.6, 0.05)
            b.with(part: part, pivot: shoulder) { m in
                if !v.armored && !skeletal && !synthetic {
                    m.tinted { mm in mm.mat(.cloth) { k in k.limb(from: shoulder, to: elbow + float3(0, 0.08, 0), r0: armR * 1.1, r1: armR * 0.95, float3(1, 1, 1)) } }
                    m.mat(skinMat) { mm in mm.limb(from: elbow + float3(0, 0.08, 0), to: elbow, r0: armR * 0.92, r1: armR * 0.85, v.skin) }
                } else {
                    m.mat(sleeveMat) { mm in mm.limb(from: shoulder, to: elbow, r0: armR, r1: armR * 0.85, sleeve) }
                }
                m.joint(2, at: elbow) { j in
                    j.mat(sleeveMat) { mm in mm.limb(from: elbow, to: wrist, r0: armR * 0.85, r1: armR * 0.68, v.armored ? sleeve : v.skin) }
                    if v.armored && !synthetic {
                        j.mat(.leather) { mm in mm.cylinder(from: wrist + float3(0, 0.12, 0), to: wrist, r0: armR * 0.95, r1: armR * 0.85, segments: 8, rgb(0x5A3E26), caps: false) }
                    }
                    j.mat(skinMat) { mm in mm.sphere(center: hand, radius: float3(0.042, 0.05, 0.045), rings: 4, segments: 8, v.skin) }
                    if side > 0 {
                        let h = float3(shoulderX, shoulderY - 0.6, 0.06)
                        // rest pose rotates the forearm ~1 rad forward; tilt the weapon back so it is held naturally
                        let cancel: Float
                        switch v.weapon {
                        case .spear: cancel = 0.88
                        case .pike: cancel = 0.98
                        case .lance: cancel = 0.9
                        case .rifle, .musket, .crossbow, .heavyGun, .laserGun, .plasmaGun, .rocketLauncher: cancel = 0.98
                        case .staff: cancel = 0.98
                        case .sword, .axe, .club, .hammer, .scythe, .blades: cancel = 0.35
                        default: cancel = 0
                        }
                        j.rotated(cancel, about: h) { w in buildWeapon(&w, v, hand: h) }
                    } else {
                        let h = float3(-shoulderX - 0.02, shoulderY - 0.55, 0.12)
                        // keep the shield / bow upright in the guard pose
                        j.rotated(1.27, about: h) { w in buildShield(&w, v, hand: h) }
                    }
                }
            }
        }
    }

    static func buildShield(_ m: inout MeshBuilder, _ v: UnitVisual, hand: float3) {
        switch v.shield {
        case .none: break
        case .round:
            m.tinted { mm in mm.mat(.wood) { k in k.cylinder(from: hand + float3(-0.05, 0.05, 0.08), to: hand + float3(-0.05, 0.05, 0.12), r0: 0.3, r1: 0.29, segments: 16, float3(1, 1, 1)) } }
            m.mat(.metal) { k in
                k.cylinder(from: hand + float3(-0.05, 0.05, 0.075), to: hand + float3(-0.05, 0.05, 0.125), r0: 0.31, r1: 0.31, segments: 16, rgb(0x8A7A5A), caps: false)
                k.sphere(center: hand + float3(-0.05, 0.05, 0.13), radius: float3(0.07, 0.07, 0.05), rings: 4, segments: 8, rgb(0xB0A070))
            }
        case .kite:
            m.tinted { mm in
                mm.mat(.wood) { k in
                    k.box(center: hand + float3(-0.05, 0.12, 0.12), size: float3(0.4, 0.42, 0.04), float3(1, 1, 1))
                    k.box(translation(hand + float3(-0.05, -0.12, 0.12)) * rotationZ(.pi / 4) * scaling(float3(0.28, 0.28, 0.04)), float3(1, 1, 1))
                }
            }
            m.mat(.metal) { k in
                k.box(center: hand + float3(-0.05, 0.12, 0.145), size: float3(0.05, 0.44, 0.015), v.armor)
                k.box(center: hand + float3(-0.05, 0.32, 0.12), size: float3(0.42, 0.03, 0.05), v.armor)
            }
        case .tower:
            m.tinted { mm in mm.mat(.wood) { k in k.box(center: hand + float3(-0.05, 0.1, 0.13), size: float3(0.5, 0.92, 0.05), float3(1, 1, 1)) } }
            m.mat(.metal) { k in
                k.sphere(center: hand + float3(-0.05, 0.1, 0.165), radius: float3(0.08, 0.08, 0.04), rings: 4, segments: 8, rgb(0xD9A93A))
                k.box(center: hand + float3(-0.05, 0.56, 0.13), size: float3(0.52, 0.03, 0.06), rgb(0xD9A93A))
                k.box(center: hand + float3(-0.05, -0.36, 0.13), size: float3(0.52, 0.03, 0.06), rgb(0xD9A93A))
            }
        }
        if v.weapon == .bow {
            let c = rgb(0x6B4423)
            m.mat(.wood) { k in
                k.cylinder(from: hand + float3(0, -0.3, 0.1), to: hand + float3(0, 0.3, 0.1), r0: 0.022, r1: 0.022, segments: 6, c)
                k.cylinder(from: hand + float3(0, 0.3, 0.1), to: hand + float3(0, 0.56, 0.0), r0: 0.02, r1: 0.012, segments: 6, c)
                k.cylinder(from: hand + float3(0, -0.3, 0.1), to: hand + float3(0, -0.56, 0.0), r0: 0.02, r1: 0.012, segments: 6, c)
            }
            m.mat(.matte) { k in k.box(center: hand + float3(0, 0, 0.0), size: float3(0.006, 1.1, 0.006), rgb(0xDDDDCC)) }
        }
    }

    static func buildHeadgear(_ b: inout MeshBuilder, _ v: UnitVisual, headY: Float) {
        let top = headY + 0.135
        switch v.head {
        case .bare, .skull: break
        case .cap:
            b.tinted(0.7) { m in m.box(center: float3(0, top, 0), size: float3(0.28, 0.08, 0.28), float3(0.8, 0.8, 0.8)) }
        case .helmet:
            b.sphere(center: float3(0, top - 0.04, 0), radius: float3(0.16, 0.12, 0.16), rings: 3, segments: 7, v.armor)
            b.box(center: float3(0, headY - 0.0, 0.14), size: float3(0.04, 0.14, 0.03), v.armor)
        case .greatHelm:
            b.box(center: float3(0, headY + 0.02, 0), size: float3(0.3, 0.34, 0.3), v.armor)
            b.box(center: float3(0, headY + 0.04, 0.152), size: float3(0.22, 0.03, 0.01), rgb(0x111111))
            b.tinted { m in m.box(center: float3(0, top + 0.12, -0.02), size: float3(0.05, 0.18, 0.22), float3(1, 1, 1)) }
        case .horned:
            b.sphere(center: float3(0, top - 0.04, 0), radius: float3(0.16, 0.12, 0.16), rings: 3, segments: 7, v.armor)
            b.cone(from: float3(-0.13, top, 0), to: float3(-0.3, top + 0.2, 0.05), radius: 0.05, segments: 5, rgb(0xE8E0C8))
            b.cone(from: float3(0.13, top, 0), to: float3(0.3, top + 0.2, 0.05), radius: 0.05, segments: 5, rgb(0xE8E0C8))
        case .plumed:
            b.sphere(center: float3(0, top - 0.04, 0), radius: float3(0.16, 0.12, 0.16), rings: 3, segments: 7, v.armor)
            b.tinted { m in m.box(center: float3(0, top + 0.1, 0), size: float3(0.06, 0.14, 0.32), float3(1, 1, 1)) }
        case .hood:
            b.tinted(0.55) { m in
                m.box(center: float3(0, headY + 0.03, -0.03), size: float3(0.3, 0.32, 0.3), float3(0.45, 0.45, 0.45))
                m.cone(from: float3(0, top - 0.02, -0.06), to: float3(0, top + 0.12, -0.18), radius: 0.12, segments: 5, float3(0.45, 0.45, 0.45))
            }
            b.box(center: float3(0, headY, 0.12), size: float3(0.2, 0.2, 0.02), v.glow != float3(0, 0, 0) ? rgb(0x101010) : v.skin)
            if v.glow != float3(0, 0, 0) {
                b.glowing(3) { m in
                    m.box(center: float3(-0.05, headY + 0.02, 0.135), size: float3(0.035, 0.035, 0.01), v.glow)
                    m.box(center: float3(0.05, headY + 0.02, 0.135), size: float3(0.035, 0.035, 0.01), v.glow)
                }
            }
        case .wizardHat:
            b.tinted(0.6) { m in
                m.cylinder(from: float3(0, top - 0.02, 0), to: float3(0, top + 0.01, 0), r0: 0.26, r1: 0.26, segments: 8, float3(0.5, 0.5, 0.5))
                m.cylinder(from: float3(0, top, 0), to: float3(0.02, top + 0.22, -0.02), r0: 0.15, r1: 0.1, segments: 7, float3(0.5, 0.5, 0.5))
                m.cone(from: float3(0.02, top + 0.22, -0.02), to: float3(0.1, top + 0.42, -0.12), radius: 0.1, segments: 7, float3(0.5, 0.5, 0.5))
            }
        case .crown:
            let gold = rgb(0xE8B830)
            b.cylinder(from: float3(0, top - 0.03, 0), to: float3(0, top + 0.05, 0), r0: 0.15, r1: 0.15, segments: 8, gold, caps: false)
            for i in 0..<5 {
                let a = Float(i) / 5 * 2 * .pi
                b.cone(from: float3(sinf(a) * 0.13, top + 0.05, cosf(a) * 0.13), to: float3(sinf(a) * 0.14, top + 0.14, cosf(a) * 0.14), radius: 0.03, segments: 4, gold)
            }
            b.glowing(1.5) { m in m.box(center: float3(0, top + 0.01, 0.15), size: float3(0.04, 0.04, 0.02), rgb(0xE02040)) }
        case .tricorn:
            b.box(center: float3(0, top, 0), size: float3(0.38, 0.05, 0.34), rgb(0x1C1C1E))
            b.box(center: float3(0, top + 0.06, 0), size: float3(0.22, 0.1, 0.22), rgb(0x1C1C1E))
            b.box(center: float3(0.12, top + 0.05, 0.12), size: float3(0.05, 0.05, 0.05), rgb(0xE8E0C8))
        case .combatHelmet:
            b.sphere(center: float3(0, top - 0.03, 0), radius: float3(0.17, 0.12, 0.18), rings: 3, segments: 8, v.armor * 0.9)
            b.box(center: float3(0, top - 0.09, 0.0), size: float3(0.36, 0.03, 0.38), v.armor * 0.85)
            b.box(center: float3(0, headY + 0.04, 0.13), size: float3(0.2, 0.05, 0.02), rgb(0x1A1A1A))
        case .robot:
            b.box(center: float3(0, headY + 0.02, 0), size: float3(0.3, 0.3, 0.3), v.armor)
            b.box(center: float3(0, headY + 0.2, 0), size: float3(0.04, 0.12, 0.04), v.armor * 0.8)
            b.glowing(4) { m in m.box(center: float3(0, headY + 0.05, 0.152), size: float3(0.24, 0.06, 0.01), v.glow == float3(0, 0, 0) ? float3(1, 0.2, 0.2) : v.glow) }
        case .alien:
            b.sphere(center: float3(0, headY + 0.08, -0.02), radius: float3(0.2, 0.26, 0.24), rings: 4, segments: 8, v.skin)
            b.sphere(center: float3(-0.08, headY + 0.03, 0.17), radius: float3(0.07, 0.05, 0.03), rings: 3, segments: 6, rgb(0x050505))
            b.sphere(center: float3(0.08, headY + 0.03, 0.17), radius: float3(0.07, 0.05, 0.03), rings: 3, segments: 6, rgb(0x050505))
            if v.glow != float3(0, 0, 0) {
                b.glowing(2) { m in
                    m.box(center: float3(-0.08, headY + 0.04, 0.2), size: float3(0.03, 0.02, 0.01), v.glow)
                    m.box(center: float3(0.08, headY + 0.04, 0.2), size: float3(0.03, 0.02, 0.01), v.glow)
                }
            }
        case .cyclops:
            b.box(center: float3(0, headY + 0.03, 0.127), size: float3(0.14, 0.11, 0.01), rgb(0xF4F0E8))
            b.box(center: float3(0, headY + 0.03, 0.132), size: float3(0.06, 0.07, 0.01), rgb(0x3A6A2A))
            b.box(center: float3(0, headY + 0.11, 0.12), size: float3(0.2, 0.04, 0.03), v.skin * 0.7)
        case .bull:
            b.box(center: float3(0, headY - 0.02, 0.16), size: float3(0.18, 0.16, 0.16), v.skin * 0.85)
            b.box(center: float3(0, headY - 0.04, 0.245), size: float3(0.14, 0.08, 0.01), rgb(0x2A1A14))
            b.cone(from: float3(-0.12, top - 0.02, 0), to: float3(-0.36, top + 0.08, 0.12), radius: 0.05, segments: 5, rgb(0xE8E0C8))
            b.cone(from: float3(0.12, top - 0.02, 0), to: float3(0.36, top + 0.08, 0.12), radius: 0.05, segments: 5, rgb(0xE8E0C8))
        case .kabuto:
            let lac = v.armor
            b.sphere(center: float3(0, top - 0.03, -0.01), radius: float3(0.17, 0.13, 0.18), rings: 4, segments: 9, rgb(0x1E1A1A))
            // flared neck guard
            b.cylinder(from: float3(0, top - 0.06, -0.01), to: float3(0, top - 0.2, -0.04), r0: 0.17, r1: 0.27, segments: 9, lac, caps: false)
            b.box(center: float3(0, headY - 0.02, 0.13), size: float3(0.2, 0.12, 0.02), rgb(0x2A1414))   // face mask
            let crest = rgb(0xE0B040)
            b.box(translation(float3(-0.07, top + 0.08, 0.15)) * rotationZ(0.45) * scaling(float3(0.03, 0.22, 0.015)), crest)
            b.box(translation(float3(0.07, top + 0.08, 0.15)) * rotationZ(-0.45) * scaling(float3(0.03, 0.22, 0.015)), crest)
        case .jingasa:
            b.tinted(0.45) { m in
                m.cylinder(from: float3(0, top - 0.04, 0), to: float3(0, top + 0.09, 0), r0: 0.32, r1: 0.03, segments: 9, float3(0.55, 0.5, 0.4))
            }
        case .bandana:
            b.tinted(0.9) { m in
                m.sphere(center: float3(0, top - 0.04, -0.01), radius: float3(0.125, 0.07, 0.13), rings: 3, segments: 8, float3(0.9, 0.9, 0.9))
                m.box(center: float3(0, top - 0.06, -0.14), size: float3(0.06, 0.06, 0.05), float3(0.9, 0.9, 0.9))
                m.box(translation(float3(0.02, top - 0.14, -0.17)) * rotationX(0.4) * scaling(float3(0.05, 0.14, 0.015)), float3(0.9, 0.9, 0.9))
            }
        case .spaceHelm:
            b.sphere(center: float3(0, headY + 0.03, 0), radius: float3(0.17, 0.18, 0.18), rings: 4, segments: 9, v.armor)
            b.box(center: float3(0, headY - 0.07, 0.13), size: float3(0.12, 0.08, 0.08), v.armor * 0.7)   // grille
            b.glowing(3) { m in
                m.box(center: float3(-0.06, headY + 0.04, 0.165), size: float3(0.05, 0.035, 0.01), v.glow == float3(0, 0, 0) ? float3(1, 0.2, 0.15) : v.glow)
                m.box(center: float3(0.06, headY + 0.04, 0.165), size: float3(0.05, 0.035, 0.01), v.glow == float3(0, 0, 0) ? float3(1, 0.2, 0.15) : v.glow)
            }
        case .bearskin:
            b.cylinder(from: float3(0, top - 0.06, 0), to: float3(0, top + 0.32, 0), r0: 0.16, r1: 0.14, segments: 7, rgb(0x141414))
            b.tinted { m in m.box(center: float3(0.1, top + 0.15, 0.06), size: float3(0.04, 0.12, 0.04), float3(1, 1, 1)) }
        }
    }

    static func buildWeapon(_ b: inout MeshBuilder, _ v: UnitVisual, hand h: float3) {
        let oldAuto = b.autoMetal, oldMat = b.material
        b.autoMetal = true
        b.material = .auto
        defer { b.autoMetal = oldAuto; b.material = oldMat }
        let wood = rgb(0x6B4A2E), blade = rgb(0xC8CDD4)
        switch v.weapon {
        case .none:
            if v.glow != float3(0, 0, 0) || v.scale > 2 {
                // big fists
                b.box(center: h + float3(0, -0.02, 0), size: float3(0.22, 0.22, 0.22), v.skin)
            }
        case .sword:
            b.box(center: h + float3(0, 0, 0.0), size: float3(0.2, 0.04, 0.05), rgb(0x8A7030))
            if v.glow != float3(0, 0, 0) {
                b.glowing(1.6) { m in m.box(center: h + float3(0, 0, 0.45), size: float3(0.05, 0.08, 0.8), v.glow) }
            } else {
                b.box(center: h + float3(0, 0, 0.45), size: float3(0.04, 0.08, 0.8), blade)
            }
        case .spear, .lance, .pike:
            let length: Float = v.weapon == .pike ? 4.2 : (v.weapon == .lance ? 3.2 : 2.6)
            let back: Float = v.weapon == .lance ? 0.4 : 0.7
            b.box(center: h + float3(0, 0, (length - back) * 0.5 - back * 0.5), size: float3(0.05, 0.05, length), wood)
            b.cone(from: h + float3(0, 0, length - back * 1.2), to: h + float3(0, 0, length - back * 1.2 + 0.3), radius: 0.06, segments: 4, blade)
            if v.weapon == .lance {
                b.cylinder(from: h + float3(0, 0, -0.1), to: h + float3(0, 0, 0.3), r0: 0.06, r1: 0.12, segments: 6, blade)
            }
        case .axe:
            b.box(center: h + float3(0, 0, 0.35), size: float3(0.06, 0.06, 0.9), wood)
            b.box(center: h + float3(0, 0.1, 0.72), size: float3(0.04, 0.3, 0.22), blade)
        case .club:
            b.cylinder(from: h + float3(0, 0, -0.05), to: h + float3(0, 0, 0.75), r0: 0.04, r1: 0.11, segments: 6, rgb(0x5A3E26))
        case .hammer:
            b.box(center: h + float3(0, 0, 0.35), size: float3(0.06, 0.06, 1.0), wood)
            b.box(center: h + float3(0, 0, 0.85), size: float3(0.22, 0.38, 0.24), rgb(0x55585F))
        case .scythe:
            b.box(center: h + float3(0, 0, 0.6), size: float3(0.05, 0.05, 1.6), wood)
            b.box(translation(h + float3(0, 0.18, 1.35)) * rotationX(0.3), blade * 0.9)
            b.box(center: h + float3(0, 0.2, 1.38), size: float3(0.03, 0.45, 0.08), blade)
        case .bow:
            break // held in left hand
        case .crossbow:
            b.box(center: h + float3(-0.1, 0.05, 0.3), size: float3(0.06, 0.07, 0.6), wood)
            b.box(center: h + float3(-0.1, 0.05, 0.55), size: float3(0.6, 0.04, 0.05), rgb(0x55585F))
        case .musket:
            b.box(center: h + float3(-0.12, 0.05, 0.2), size: float3(0.07, 0.1, 0.5), wood)
            b.box(center: h + float3(-0.12, 0.08, 0.85), size: float3(0.04, 0.04, 0.9), rgb(0x3A3A3C))
            b.box(center: h + float3(-0.12, 0.0, 0.65), size: float3(0.02, 0.06, 0.1), blade)
        case .sling:
            b.box(center: h + float3(0, -0.15, 0.02), size: float3(0.02, 0.3, 0.02), rgb(0xC0A070))
            b.box(center: h + float3(0, -0.32, 0.02), size: float3(0.08, 0.06, 0.08), rgb(0x8A8070))
        case .staff:
            b.box(center: h + float3(0, 0.3, 0.05), size: float3(0.06, 1.9, 0.06), rgb(0x4A3220))
            b.glowing(3) { m in m.sphere(center: h + float3(0, 1.32, 0.05), radius: float3(0.12, 0.12, 0.12), rings: 3, segments: 6, v.glow) }
        case .rifle:
            b.box(center: h + float3(-0.12, 0.05, 0.15), size: float3(0.07, 0.1, 0.45), rgb(0x3A3328))
            b.box(center: h + float3(-0.12, 0.08, 0.6), size: float3(0.05, 0.06, 0.6), rgb(0x2A2A2C))
            b.box(center: h + float3(-0.12, 0.15, 0.3), size: float3(0.04, 0.05, 0.18), rgb(0x1A1A1A))
        case .heavyGun:
            b.box(center: h + float3(-0.12, 0.06, 0.25), size: float3(0.14, 0.16, 0.6), rgb(0x2A2A2C))
            b.cylinder(from: h + float3(-0.12, 0.08, 0.5), to: h + float3(-0.12, 0.08, 1.15), r0: 0.05, r1: 0.04, segments: 6, rgb(0x1E1E20))
            b.box(center: h + float3(-0.02, -0.06, 0.2), size: float3(0.1, 0.12, 0.14), rgb(0x4A4A30))
        case .rocketLauncher:
            b.cylinder(from: h + float3(-0.05, 0.55, -0.5), to: h + float3(-0.05, 0.55, 0.75), r0: 0.11, r1: 0.11, segments: 8, v.armor == rgb(0x8A8F98) ? rgb(0x4A5A3A) : v.armor * 0.9)
            b.cylinder(from: h + float3(-0.05, 0.55, 0.7), to: h + float3(-0.05, 0.55, 0.8), r0: 0.13, r1: 0.13, segments: 8, rgb(0x222222))
        case .laserGun:
            b.box(center: h + float3(-0.1, 0.05, 0.25), size: float3(0.08, 0.12, 0.55), rgb(0x2C2C34))
            b.glowing(3) { m in
                m.box(center: h + float3(-0.1, 0.05, 0.55), size: float3(0.05, 0.05, 0.06), v.glow == float3(0, 0, 0) ? float3(1, 0.3, 0.2) : v.glow)
                m.box(center: h + float3(-0.1, 0.11, 0.25), size: float3(0.02, 0.02, 0.4), v.glow == float3(0, 0, 0) ? float3(1, 0.3, 0.2) : v.glow)
            }
        case .plasmaGun:
            b.box(center: h + float3(-0.1, 0.05, 0.25), size: float3(0.16, 0.18, 0.6), rgb(0x2C2C34))
            b.glowing(3) { m in
                m.cylinder(from: h + float3(-0.1, 0.05, 0.1), to: h + float3(-0.1, 0.05, 0.45), r0: 0.12, r1: 0.12, segments: 6, v.glow)
                m.sphere(center: h + float3(-0.1, 0.05, 0.6), radius: float3(0.08, 0.08, 0.08), rings: 3, segments: 6, v.glow)
            }
        case .blades:
            b.glowing(2.5) { m in m.box(center: h + float3(0, 0, 0.5), size: float3(0.03, 0.12, 0.9), v.glow) }
        case .claws:
            for dx in [Float(-0.05), 0, 0.05] {
                b.cone(from: h + float3(dx, -0.02, 0.05), to: h + float3(dx, -0.08, 0.3), radius: 0.025, segments: 4, rgb(0x1A1414))
            }
        case .katana:
            b.box(center: h + float3(0, 0, -0.05), size: float3(0.035, 0.035, 0.28), rgb(0x1A1414))   // wrapped grip
            b.box(center: h + float3(0, 0, 0.1), size: float3(0.09, 0.09, 0.015), rgb(0x8A7030))      // tsuba
            b.box(translation(h + float3(0, 0.03, 0.5)) * rotationX(-0.07) * scaling(float3(0.02, 0.05, 0.8)), blade)
        case .cutlass:
            b.box(center: h + float3(0, 0, 0.02), size: float3(0.12, 0.1, 0.04), rgb(0xB8902A))       // basket guard
            b.box(translation(h + float3(0, 0.02, 0.36)) * rotationX(-0.12) * scaling(float3(0.025, 0.09, 0.62)), blade)
        case .pistol:
            b.box(center: h + float3(0, -0.04, 0.02), size: float3(0.05, 0.12, 0.08), wood)
            b.box(center: h + float3(0, 0.02, 0.2), size: float3(0.035, 0.04, 0.32), rgb(0x2A2A2C))
        case .bolter:
            b.box(center: h + float3(-0.12, 0.06, 0.25), size: float3(0.14, 0.2, 0.6), rgb(0x22252A))
            b.box(center: h + float3(-0.12, -0.08, 0.2), size: float3(0.08, 0.16, 0.1), rgb(0x22252A))      // magazine
            b.box(center: h + float3(-0.12, 0.08, 0.62), size: float3(0.08, 0.08, 0.16), rgb(0x16181C))
            b.box(center: h + float3(-0.12, 0.17, 0.25), size: float3(0.06, 0.04, 0.4), rgb(0xC8A040))       // brass trim
        case .chainsword:
            b.box(center: h + float3(0, 0, 0.02), size: float3(0.08, 0.1, 0.16), rgb(0x22252A))
            b.box(center: h + float3(0, 0.02, 0.5), size: float3(0.05, 0.13, 0.8), rgb(0x3A3E44))
            b.box(center: h + float3(0, 0.09, 0.5), size: float3(0.055, 0.025, 0.8), rgb(0xD0A030))         // teeth
        case .bomb:
            b.sphere(center: h + float3(0, -0.02, 0.06), radius: float3(0.12, 0.12, 0.12), rings: 3, segments: 6, rgb(0x1A1A1A))
            b.glowing(3) { m in m.box(center: h + float3(0, 0.12, 0.06), size: float3(0.03, 0.06, 0.03), rgb(0xFFB040)) }
        }
    }

    static func buildHorse(_ b: inout MeshBuilder, _ v: UnitVisual, armored: Bool) {
        let c = v.mountColor
        let dark = c * 0.55
        let hoof = rgb(0x2A2018)
        // barrel body, chest and hindquarters
        b.mat(.skin) { m in
            m.sphere(center: float3(0, 1.3, 0.05), radius: float3(0.33, 0.36, 0.82), rings: 7, segments: 12, c)
            m.sphere(center: float3(0, 1.36, 0.6), radius: float3(0.31, 0.38, 0.36), rings: 6, segments: 12, c)
            m.sphere(center: float3(0, 1.38, -0.55), radius: float3(0.34, 0.38, 0.4), rings: 6, segments: 12, c)
            // neck and head
            m.cylinder(from: float3(0, 1.5, 0.75), to: float3(0, 2.0, 1.12), r0: 0.24, r1: 0.15, segments: 10, c, caps: false, squash: 0.75)
            m.sphere(center: float3(0, 2.02, 1.12), radius: float3(0.13, 0.15, 0.16), rings: 5, segments: 10, c)
            m.cylinder(from: float3(0, 2.0, 1.18), to: float3(0, 1.82, 1.52), r0: 0.12, r1: 0.085, segments: 10, c, caps: false, squash: 0.9)
            m.sphere(center: float3(0, 1.82, 1.52), radius: float3(0.085, 0.08, 0.08), rings: 4, segments: 8, c * 0.85)
            m.cone(from: float3(-0.07, 2.12, 1.06), to: float3(-0.09, 2.27, 1.02), radius: 0.035, segments: 6, c)
            m.cone(from: float3(0.07, 2.12, 1.06), to: float3(0.09, 2.27, 1.02), radius: 0.035, segments: 6, c)
        }
        b.mat(.matte) { m in
            m.sphere(center: float3(-0.1, 2.05, 1.22), radius: float3(0.018, 0.02, 0.02), rings: 3, segments: 6, rgb(0x0E0A08))
            m.sphere(center: float3(0.1, 2.05, 1.22), radius: float3(0.018, 0.02, 0.02), rings: 3, segments: 6, rgb(0x0E0A08))
        }
        b.mat(.hair) { m in
            m.cylinder(from: float3(0, 1.78, 0.72), to: float3(0, 2.2, 1.06), r0: 0.06, r1: 0.04, segments: 6, dark, squash: 0.5)
            m.cylinder(from: float3(0, 1.48, -0.92), to: float3(0, 0.85, -1.08), r0: 0.07, r1: 0.04, segments: 7, dark)
        }
        if armored {
            b.tinted { m in
                m.mat(.cloth) { mm in
                    mm.cylinder(from: float3(0, 1.45, 0.05), to: float3(0, 0.95, 0.05), r0: 0.37, r1: 0.4, segments: 14, float3(1, 1, 1), caps: false, squash: 2.4)
                }
            }
            b.mat(.metal) { m in m.cylinder(from: float3(0, 1.82, 1.15), to: float3(0, 1.84, 1.5), r0: 0.13, r1: 0.09, segments: 8, v.armor, caps: false, squash: 0.85) }
        } else {
            b.tinted(0.9) { m in m.mat(.cloth) { mm in mm.box(center: float3(0, 1.63, -0.05), size: float3(0.7, 0.04, 0.62), float3(1, 1, 1)) } }
        }
        b.mat(.leather) { m in
            m.sphere(center: float3(0, 1.67, -0.05), radius: float3(0.22, 0.07, 0.28), rings: 4, segments: 10, rgb(0x3B2A1C))
            m.cylinder(from: float3(0, 1.9, 1.38), to: float3(0, 1.8, 1.2), r0: 0.1, r1: 0.12, segments: 8, rgb(0x2A1E14), caps: false)
        }
        // jointed legs
        for side in [Float(-1), 1] {
            for front in [true, false] {
                let z: Float = front ? 0.62 : -0.6
                let top = float3(side * 0.19, 1.18, z)
                let knee = float3(side * 0.19, 0.62, z + (front ? 0.02 : -0.08))
                let foot = float3(side * 0.19, 0.08, z + (front ? 0.04 : 0.0))
                b.with(part: front ? .mountFront : .mountBack, pivot: top) { m in
                    m.mat(.skin) { mm in mm.limb(from: top, to: knee, r0: front ? 0.1 : 0.13, r1: 0.055, c) }
                    m.joint(1, at: knee) { j in
                        j.mat(.skin) { mm in mm.limb(from: knee, to: foot + float3(0, 0.06, 0), r0: 0.05, r1: 0.045, c) }
                        j.mat(.hair) { mm in mm.cylinder(from: foot + float3(0, 0.16, 0), to: foot + float3(0, 0.04, 0), r0: 0.05, r1: 0.065, segments: 8, armored ? c * 1.15 : dark, caps: false) }
                        j.mat(.matte) { mm in mm.cylinder(from: foot + float3(0, 0.05, 0.01), to: foot + float3(0, -0.07, 0.02), r0: 0.06, r1: 0.068, segments: 8, hoof) }
                    }
                }
            }
        }
        if v.glow != float3(0, 0, 0) {
            b.glowing(3) { m in
                m.sphere(center: float3(-0.1, 2.05, 1.23), radius: float3(0.02, 0.02, 0.02), rings: 3, segments: 5, v.glow)
                m.sphere(center: float3(0.1, 2.05, 1.23), radius: float3(0.02, 0.02, 0.02), rings: 3, segments: 5, v.glow)
            }
        }
    }

    static func buildWolf(_ b: inout MeshBuilder, _ v: UnitVisual) {
        let c = v.mountColor
        b.box(center: float3(0, 0.85, 0), size: float3(0.5, 0.5, 1.3), c)
        b.box(center: float3(0, 1.0, 0.25), size: float3(0.58, 0.58, 0.6), c * 0.85)
        b.box(center: float3(0, 1.1, 0.8), size: float3(0.36, 0.36, 0.42), c)
        b.box(center: float3(0, 1.0, 1.1), size: float3(0.2, 0.18, 0.3), c * 0.9)
        b.cone(from: float3(-0.12, 1.26, 0.75), to: float3(-0.13, 1.45, 0.72), radius: 0.06, segments: 4, c * 0.7)
        b.cone(from: float3(0.12, 1.26, 0.75), to: float3(0.13, 1.45, 0.72), radius: 0.06, segments: 4, c * 0.7)
        b.box(center: float3(0, 1.1, 1.26), size: float3(0.08, 0.06, 0.03), rgb(0x111111))
        b.box(translation(float3(0, 0.95, -0.78)) * rotationX(-0.9) * scaling(float3(0.12, 0.55, 0.12)), c * 0.8)
        b.tinted(0.9) { m in m.box(center: float3(0, 1.12, -0.05), size: float3(0.54, 0.06, 0.5), float3(1, 1, 1)) }
        for side in [Float(-1), 1] {
            b.with(part: .mountFront, pivot: float3(side * 0.18, 0.75, 0.45)) { m in
                m.box(center: float3(side * 0.18, 0.38, 0.45), size: float3(0.12, 0.76, 0.14), c)
            }
            b.with(part: .mountBack, pivot: float3(side * 0.18, 0.75, -0.45)) { m in
                m.box(center: float3(side * 0.18, 0.38, -0.45), size: float3(0.12, 0.76, 0.14), c)
            }
        }
    }

    /// Raptor or tyrannosaur: a two-legged dinosaur balanced by its tail.
    static func buildTheropod(_ b: inout MeshBuilder, _ v: UnitVisual, rex: Bool) {
        let c = v.mountColor, belly = c * 1.35, dark = c * 0.55
        let hipY: Float = rex ? 1.05 : 0.95
        b.mat(.skin) { m in
            m.sphere(center: float3(0, hipY + 0.05, 0.05), radius: rex ? float3(0.3, 0.36, 0.62) : float3(0.2, 0.24, 0.5), rings: 6, segments: 10, c)
            m.sphere(center: float3(0, hipY - 0.05, 0.12), radius: rex ? float3(0.26, 0.26, 0.48) : float3(0.17, 0.18, 0.38), rings: 5, segments: 9, belly)
            // neck and head
            let neckTop = rex ? float3(0, hipY + 0.45, 0.72) : float3(0, hipY + 0.42, 0.62)
            m.cylinder(from: float3(0, hipY + 0.12, 0.42), to: neckTop, r0: rex ? 0.22 : 0.12, r1: rex ? 0.2 : 0.085, segments: 8, c)
            if rex {
                m.sphere(center: neckTop + float3(0, 0.05, 0.25), radius: float3(0.22, 0.24, 0.42), rings: 5, segments: 9, c)
                m.sphere(center: neckTop + float3(0, -0.12, 0.3), radius: float3(0.18, 0.08, 0.36), rings: 4, segments: 8, c * 1.1)   // lower jaw
                m.box(center: neckTop + float3(0, -0.05, 0.36), size: float3(0.3, 0.035, 0.5), rgb(0xE8E0C8)) // teeth
            } else {
                m.sphere(center: neckTop + float3(0, 0.02, 0.16), radius: float3(0.09, 0.1, 0.22), rings: 4, segments: 8, c)
                m.sphere(center: neckTop + float3(0, -0.05, 0.17), radius: float3(0.07, 0.04, 0.18), rings: 3, segments: 7, c * 1.1)
            }
            let eyeY = neckTop.y + (rex ? 0.14 : 0.06), eyeZ = neckTop.z + (rex ? 0.3 : 0.2), eyeX: Float = rex ? 0.2 : 0.085
            m.box(center: float3(-eyeX, eyeY, eyeZ), size: float3(0.02, 0.04, 0.05), rgb(0xE0A020))
            m.box(center: float3(eyeX, eyeY, eyeZ), size: float3(0.02, 0.04, 0.05), rgb(0xE0A020))
            // tail
            m.cylinder(from: float3(0, hipY + 0.08, -0.35), to: float3(0, hipY + 0.12, -1.0), r0: rex ? 0.26 : 0.16, r1: rex ? 0.15 : 0.09, segments: 8, c)
            m.cone(from: float3(0, hipY + 0.12, -0.98), to: float3(0, hipY + 0.16, rex ? -2.0 : -1.75), radius: rex ? 0.15 : 0.09, segments: 7, c)
            // stripes along the back
            for k in 0..<5 {
                let z = 0.4 - Float(k) * 0.3
                m.box(center: float3(0, hipY + (rex ? 0.38 : 0.27), z), size: float3(rex ? 0.36 : 0.24, 0.04, 0.08), dark)
            }
            // little arms
            for side in [Float(-1), 1] {
                let sx = side * (rex ? 0.24 : 0.15)
                m.cylinder(from: float3(sx, hipY + 0.05, 0.42), to: float3(sx, hipY - 0.12, rex ? 0.6 : 0.58), r0: rex ? 0.06 : 0.04, r1: 0.03, segments: 5, c)
                if !rex { m.cone(from: float3(sx, hipY - 0.12, 0.58), to: float3(sx, hipY - 0.22, 0.66), radius: 0.025, segments: 4, rgb(0x2A2420)) }
            }
        }
        // legs swing on the walk cycle (parts 1 and 2)
        for (side, part) in [(Float(-1), Part.leftLeg), (Float(1), Part.rightLeg)] {
            let sx = side * (rex ? 0.24 : 0.15)
            b.with(part: part, pivot: float3(sx, hipY, 0.0)) { m in
                m.mat(.skin) { mm in
                    mm.sphere(center: float3(sx, hipY - 0.12, 0.05), radius: rex ? float3(0.16, 0.3, 0.24) : float3(0.1, 0.22, 0.15), rings: 4, segments: 8, c)
                    mm.cylinder(from: float3(sx, hipY - 0.35, 0.12), to: float3(sx, 0.18, -0.1), r0: rex ? 0.11 : 0.06, r1: rex ? 0.08 : 0.045, segments: 6, c)
                    mm.cylinder(from: float3(sx, 0.18, -0.1), to: float3(sx, 0.03, 0.0), r0: rex ? 0.08 : 0.045, r1: rex ? 0.07 : 0.04, segments: 6, c)
                }
                m.box(center: float3(sx, 0.03, 0.12), size: rex ? float3(0.24, 0.06, 0.34) : float3(0.12, 0.04, 0.22), dark)
                if !rex { m.cone(from: float3(sx, 0.07, 0.1), to: float3(sx, 0.2, 0.2), radius: 0.025, segments: 4, rgb(0x2A2420)) } // sickle claw
            }
        }
    }

    static func buildTriceratops(_ b: inout MeshBuilder, _ v: UnitVisual) {
        let c = v.mountColor, horn = rgb(0xE8DEC4), frill = c * 0.6 + rgb(0xB0603A) * 0.5
        b.mat(.skin) { m in
            m.sphere(center: float3(0, 1.15, -0.1), radius: float3(0.62, 0.6, 1.1), rings: 6, segments: 11, c)
            m.sphere(center: float3(0, 1.0, 1.05), radius: float3(0.38, 0.36, 0.48), rings: 5, segments: 9, c)
            m.cone(from: float3(0, 0.9, 1.45), to: float3(0, 0.78, 1.75), radius: 0.16, segments: 6, c * 0.9)         // beak
            m.cylinder(from: float3(0, 1.15, -1.0), to: float3(0, 0.95, -1.8), r0: 0.28, r1: 0.12, segments: 7, c)
            m.cone(from: float3(0, 0.95, -1.78), to: float3(0, 0.8, -2.3), radius: 0.12, segments: 6, c)
        }
        // bony frill
        b.mat(.skin) { m in
            m.sphere(center: float3(0, 1.42, 0.78), radius: float3(0.58, 0.46, 0.07), rings: 4, segments: 10, frill)
            m.sphere(center: float3(0, 1.43, 0.8), radius: float3(0.42, 0.32, 0.075), rings: 3, segments: 9, frill * 1.3)
        }
        // three horns
        b.cone(from: float3(-0.17, 1.2, 1.2), to: float3(-0.24, 1.55, 1.85), radius: 0.07, segments: 6, horn)
        b.cone(from: float3(0.17, 1.2, 1.2), to: float3(0.24, 1.55, 1.85), radius: 0.07, segments: 6, horn)
        b.cone(from: float3(0, 1.05, 1.5), to: float3(0, 1.2, 1.8), radius: 0.06, segments: 5, horn)
        b.box(center: float3(-0.3, 1.1, 1.35), size: float3(0.02, 0.05, 0.06), rgb(0x111111))
        b.box(center: float3(0.3, 1.1, 1.35), size: float3(0.02, 0.05, 0.06), rgb(0x111111))
        for side in [Float(-1), 1] {
            b.with(part: .mountFront, pivot: float3(side * 0.42, 0.95, 0.55)) { m in
                m.cylinder(from: float3(side * 0.42, 1.0, 0.55), to: float3(side * 0.44, 0, 0.6), r0: 0.18, r1: 0.15, segments: 7, c)
            }
            b.with(part: .mountBack, pivot: float3(side * 0.45, 1.0, -0.7)) { m in
                m.cylinder(from: float3(side * 0.45, 1.05, -0.7), to: float3(side * 0.47, 0, -0.75), r0: 0.24, r1: 0.17, segments: 7, c)
            }
        }
    }

    static func buildElephant(_ b: inout MeshBuilder, _ v: UnitVisual) {
        let c = v.mountColor
        b.sphere(center: float3(0, 2.1, 0), radius: float3(1.0, 0.95, 1.5), rings: 5, segments: 9, c)
        b.sphere(center: float3(0, 2.5, 1.45), radius: float3(0.62, 0.62, 0.55), rings: 4, segments: 8, c)
        b.box(translation(float3(-0.62, 2.4, 1.3)) * rotationY(-0.4) * scaling(float3(0.08, 0.8, 0.7)), c * 0.92) // ears
        b.box(translation(float3(0.62, 2.4, 1.3)) * rotationY(0.4) * scaling(float3(0.08, 0.8, 0.7)), c * 0.92)
        b.cylinder(from: float3(0, 2.3, 1.9), to: float3(0, 1.4, 2.25), r0: 0.2, r1: 0.14, segments: 6, c)
        b.cylinder(from: float3(0, 1.4, 2.25), to: float3(0, 0.7, 2.15), r0: 0.14, r1: 0.1, segments: 6, c)
        b.cone(from: float3(-0.25, 2.05, 1.85), to: float3(-0.3, 1.7, 2.6), radius: 0.07, segments: 5, rgb(0xF0EAD8))
        b.cone(from: float3(0.25, 2.05, 1.85), to: float3(0.3, 1.7, 2.6), radius: 0.07, segments: 5, rgb(0xF0EAD8))
        // howdah
        b.tinted { m in
            m.box(center: float3(0, 3.05, -0.1), size: float3(1.3, 0.15, 1.5), float3(1, 1, 1))
            m.box(center: float3(0, 2.6, -0.1), size: float3(2.1, 0.9, 1.6), float3(0.8, 0.8, 0.8))
        }
        b.box(center: float3(-0.62, 3.35, -0.1), size: float3(0.08, 0.5, 1.5), rgb(0x6B4A2E))
        b.box(center: float3(0.62, 3.35, -0.1), size: float3(0.08, 0.5, 1.5), rgb(0x6B4A2E))
        for side in [Float(-1), 1] {
            b.with(part: .mountFront, pivot: float3(side * 0.55, 1.7, 0.85)) { m in
                m.cylinder(from: float3(side * 0.55, 1.8, 0.85), to: float3(side * 0.55, 0, 0.85), r0: 0.3, r1: 0.28, segments: 7, c)
            }
            b.with(part: .mountBack, pivot: float3(side * 0.55, 1.7, -0.85)) { m in
                m.cylinder(from: float3(side * 0.55, 1.8, -0.85), to: float3(side * 0.55, 0, -0.85), r0: 0.3, r1: 0.28, segments: 7, c)
            }
        }
    }

    static func buildGolem(_ b: inout MeshBuilder, _ v: UnitVisual) {
        let s = v.skin, d = v.armor
        b.with(part: .leftLeg, pivot: float3(-0.2, 0.8, 0)) { m in m.box(center: float3(-0.2, 0.4, 0), size: float3(0.3, 0.8, 0.32), d) }
        b.with(part: .rightLeg, pivot: float3(0.2, 0.8, 0)) { m in m.box(center: float3(0.2, 0.4, 0), size: float3(0.3, 0.8, 0.32), d) }
        b.box(center: float3(0, 0.95, 0), size: float3(0.6, 0.35, 0.42), s)
        b.box(translation(float3(0, 1.4, 0.04)) * rotationX(0.15) * scaling(float3(0.95, 0.65, 0.6)), s)
        b.tinted(0.6) { m in m.box(center: float3(0, 1.35, 0.33), size: float3(0.3, 0.3, 0.05), float3(0.6, 0.6, 0.6)) }
        b.glowing(3) { m in m.box(center: float3(0, 1.45, 0.36), size: float3(0.14, 0.14, 0.03), v.glow) }
        b.box(center: float3(0, 1.82, 0.12), size: float3(0.3, 0.25, 0.3), s)
        b.glowing(3) { m in m.box(center: float3(0, 1.84, 0.28), size: float3(0.2, 0.04, 0.02), v.glow) }
        b.with(part: .rightArm, pivot: float3(0.55, 1.6, 0)) { m in
            m.box(center: float3(0.6, 1.25, 0.05), size: float3(0.26, 0.7, 0.28), d)
            m.box(center: float3(0.62, 0.8, 0.08), size: float3(0.36, 0.36, 0.36), s)
        }
        b.with(part: .leftArm, pivot: float3(-0.55, 1.6, 0)) { m in
            m.box(center: float3(-0.6, 1.25, 0.05), size: float3(0.26, 0.7, 0.28), d)
            m.box(center: float3(-0.62, 0.8, 0.08), size: float3(0.36, 0.36, 0.36), s)
        }
    }

    static func buildTreant(_ b: inout MeshBuilder, _ v: UnitVisual) {
        let bark = v.skin, leaf = v.armor
        b.with(part: .leftLeg, pivot: float3(-0.15, 0.6, 0)) { m in m.cylinder(from: float3(-0.15, 0.6, 0), to: float3(-0.22, 0, 0.05), r0: 0.12, r1: 0.16, segments: 6, bark) }
        b.with(part: .rightLeg, pivot: float3(0.15, 0.6, 0)) { m in m.cylinder(from: float3(0.15, 0.6, 0), to: float3(0.22, 0, 0.05), r0: 0.12, r1: 0.16, segments: 6, bark) }
        b.cylinder(from: float3(0, 0.55, 0), to: float3(0, 1.6, 0), r0: 0.24, r1: 0.18, segments: 7, bark)
        b.box(center: float3(-0.07, 1.25, 0.2), size: float3(0.05, 0.05, 0.05), rgb(0xFFD060))
        b.box(center: float3(0.07, 1.25, 0.2), size: float3(0.05, 0.05, 0.05), rgb(0xFFD060))
        b.tinted(0.35) { m in
            m.sphere(center: float3(0, 1.85, 0), radius: float3(0.5, 0.4, 0.5), rings: 4, segments: 7, leaf)
            m.sphere(center: float3(0.25, 2.05, -0.1), radius: float3(0.3, 0.3, 0.3), rings: 3, segments: 6, leaf * 1.1)
            m.sphere(center: float3(-0.25, 2.0, 0.1), radius: float3(0.3, 0.28, 0.3), rings: 3, segments: 6, leaf * 0.9)
        }
        b.with(part: .rightArm, pivot: float3(0.2, 1.45, 0)) { m in
            m.cylinder(from: float3(0.2, 1.45, 0), to: float3(0.42, 0.8, 0.15), r0: 0.09, r1: 0.06, segments: 5, bark)
            m.cylinder(from: float3(0.42, 0.8, 0.15), to: float3(0.5, 0.6, 0.3), r0: 0.05, r1: 0.01, segments: 4, bark)
        }
        b.with(part: .leftArm, pivot: float3(-0.2, 1.45, 0)) { m in
            m.cylinder(from: float3(-0.2, 1.45, 0), to: float3(-0.42, 0.8, 0.15), r0: 0.09, r1: 0.06, segments: 5, bark)
            m.cylinder(from: float3(-0.42, 0.8, 0.15), to: float3(-0.5, 0.6, 0.3), r0: 0.05, r1: 0.01, segments: 4, bark)
        }
    }

    static func buildCannon(_ b: inout MeshBuilder, _ v: UnitVisual) {
        let wood = rgb(0x5A3E26), iron = v.armor
        b.tinted(0.5) { m in m.box(center: float3(0, 0.55, -0.3), size: float3(0.7, 0.25, 1.8), wood) }
        b.box(translation(float3(0, 0.3, -1.25)) * rotationX(0.5) * scaling(float3(0.3, 0.15, 0.7)), wood)
        for side in [Float(-1), 1] {
            b.cylinder(from: float3(side * 0.42, 0.6, 0.15), to: float3(side * 0.55, 0.6, 0.15), r0: 0.6, r1: 0.6, segments: 10, rgb(0x4A3420))
            b.cylinder(from: float3(side * 0.55, 0.6, 0.15), to: float3(side * 0.6, 0.6, 0.15), r0: 0.12, r1: 0.12, segments: 6, iron)
        }
        b.with(part: .siegeArm, pivot: float3(0, 0.85, 0.1)) { m in
            m.cylinder(from: float3(0, 0.85, -0.6), to: float3(0, 0.95, 1.6), r0: 0.22, r1: 0.16, segments: 9, iron)
            m.cylinder(from: float3(0, 0.95, 1.5), to: float3(0, 0.96, 1.7), r0: 0.2, r1: 0.2, segments: 9, iron)
            m.sphere(center: float3(0, 0.85, -0.65), radius: float3(0.2, 0.2, 0.15), rings: 3, segments: 7, iron)
        }
    }

    static func buildTank(_ b: inout MeshBuilder, _ v: UnitVisual) {
        let body = v.armor, dark = rgb(0x26282A)
        // tracks
        for side in [Float(-1), 1] {
            b.box(center: float3(side * 1.25, 0.5, 0), size: float3(0.6, 0.85, 4.4), dark)
            for i in 0..<5 {
                let z = -1.7 + Float(i) * 0.85
                b.cylinder(from: float3(side * 1.56, 0.45, z), to: float3(side * 1.6, 0.45, z), r0: 0.36, r1: 0.36, segments: 8, rgb(0x3C3F42))
            }
            b.box(center: float3(side * 1.25, 0.98, 0), size: float3(0.75, 0.08, 4.5), body * 0.85)
        }
        // hull
        b.box(center: float3(0, 1.05, -0.1), size: float3(2.1, 0.75, 4.0), body)
        b.box(translation(float3(0, 1.05, 2.05)) * rotationX(-0.55) * scaling(float3(2.1, 0.55, 0.6)), body)
        b.tinted(0.9) { m in m.box(center: float3(0, 1.44, -1.2), size: float3(2.12, 0.04, 0.4), float3(1, 1, 1)) }
        b.box(center: float3(0.7, 1.5, -1.7), size: float3(0.4, 0.25, 0.35), dark)
        // turret + barrel
        b.with(part: .siegeArm, pivot: float3(0, 1.75, 0.6)) { m in
            m.box(center: float3(0, 1.75, -0.1), size: float3(1.5, 0.6, 2.0), body * 1.05)
            m.box(translation(float3(0, 1.75, 1.05)) * rotationX(-0.4) * scaling(float3(1.3, 0.45, 0.5)), body * 1.05)
            m.cylinder(from: float3(0, 1.78, 1.0), to: float3(0, 1.82, 3.9), r0: 0.12, r1: 0.1, segments: 8, dark)
            m.cylinder(from: float3(0, 1.82, 3.7), to: float3(0, 1.82, 4.0), r0: 0.15, r1: 0.15, segments: 8, dark)
            m.cylinder(from: float3(0.4, 2.05, -0.4), to: float3(0.4, 2.3, -0.4), r0: 0.25, r1: 0.22, segments: 7, body * 0.9)
            m.tinted { mm in mm.box(center: float3(-0.76, 1.8, -0.2), size: float3(0.02, 0.3, 0.6), float3(1, 1, 1)) }
        }
    }

    static func buildHelicopter(_ b: inout MeshBuilder, _ v: UnitVisual) {
        let c = v.armor, dark = rgb(0x1E2022)
        b.sphere(center: float3(0, 1.4, 0.3), radius: float3(0.85, 0.85, 2.0), rings: 5, segments: 8, c)
        b.sphere(center: float3(0, 1.75, 1.5), radius: float3(0.6, 0.5, 0.8), rings: 4, segments: 7, rgb(0x2A3A48))
        b.cylinder(from: float3(0, 1.6, -1.4), to: float3(0, 1.9, -5.2), r0: 0.35, r1: 0.16, segments: 7, c)
        b.box(center: float3(0, 2.4, -5.0), size: float3(0.08, 1.2, 0.7), c)
        b.box(center: float3(0, 1.9, -4.6), size: float3(1.6, 0.06, 0.4), c)
        b.tinted { m in m.box(center: float3(0, 1.5, -0.8), size: float3(1.72, 0.25, 0.6), float3(1, 1, 1)) }
        // stub wings + rocket pods
        b.box(center: float3(0, 1.3, -0.2), size: float3(3.0, 0.08, 0.6), c)
        for side in [Float(-1.3), 1.3] {
            b.cylinder(from: float3(side, 1.1, -0.6), to: float3(side, 1.1, 0.5), r0: 0.18, r1: 0.18, segments: 7, dark)
        }
        // skids
        for side in [Float(-0.7), 0.7] {
            b.box(center: float3(side, 0.15, 0.3), size: float3(0.08, 0.08, 3.0), dark)
            b.box(center: float3(side, 0.45, 0.9), size: float3(0.06, 0.6, 0.06), dark)
            b.box(center: float3(side, 0.45, -0.4), size: float3(0.06, 0.6, 0.06), dark)
        }
        b.cylinder(from: float3(0, 2.2, 0.2), to: float3(0, 2.6, 0.2), r0: 0.15, r1: 0.12, segments: 6, dark)
        b.with(part: .rotor, pivot: float3(0, 2.62, 0.2)) { m in
            m.box(center: float3(0, 2.62, 0.2), size: float3(9.0, 0.04, 0.3), dark)
            m.box(center: float3(0, 2.62, 0.2), size: float3(0.3, 0.04, 9.0), dark)
        }
    }

    static func buildSaucer(_ b: inout MeshBuilder, _ v: UnitVisual) {
        let c = v.armor
        b.cylinder(from: float3(0, 0.9, 0), to: float3(0, 1.3, 0), r0: 2.6, r1: 2.6, segments: 16, c)
        b.cylinder(from: float3(0, 1.3, 0), to: float3(0, 1.75, 0), r0: 2.6, r1: 1.0, segments: 16, c * 1.08, caps: false)
        b.cylinder(from: float3(0, 0.9, 0), to: float3(0, 0.45, 0), r0: 2.6, r1: 1.1, segments: 16, c * 0.8, caps: false)
        b.tinted(0.7) { m in m.cylinder(from: float3(0, 0.47, 0), to: float3(0, 0.42, 0), r0: 1.1, r1: 1.1, segments: 12, float3(1, 1, 1)) }
        b.glowing(2) { m in m.sphere(center: float3(0, 1.8, 0), radius: float3(0.95, 0.75, 0.95), rings: 4, segments: 10, v.glow * 0.6 + float3(0.2, 0.2, 0.3)) }
        b.with(part: .rotor, pivot: float3(0, 1.1, 0)) { m in
            m.glowing(5) { mm in
                for i in 0..<10 {
                    let a = Float(i) / 10 * 2 * .pi
                    mm.box(center: float3(sinf(a) * 2.62, 1.1, cosf(a) * 2.62), size: float3(0.22, 0.14, 0.22), v.glow)
                }
            }
        }
    }

    static func buildDrone(_ b: inout MeshBuilder, _ v: UnitVisual) {
        let c = v.armor
        b.sphere(center: float3(0, 0.6, 0), radius: float3(0.35, 0.25, 0.45), rings: 3, segments: 8, c)
        b.glowing(4) { m in m.box(center: float3(0, 0.6, 0.44), size: float3(0.12, 0.08, 0.04), v.glow) }
        b.tinted(0.8) { m in m.box(center: float3(0, 0.83, 0), size: float3(0.3, 0.04, 0.4), float3(1, 1, 1)) }
        for (dx, dz) in [(Float(-0.6), Float(0.6)), (0.6, 0.6), (-0.6, -0.6), (0.6, -0.6)] {
            b.box(center: float3(dx * 0.5, 0.65, dz * 0.5), size: float3(abs(dx) * 1.0 + 0.05, 0.05, 0.08), c * 0.8)
            b.cylinder(from: float3(dx, 0.62, dz), to: float3(dx, 0.75, dz), r0: 0.05, r1: 0.05, segments: 5, c * 0.6)
            b.with(part: .rotor, pivot: float3(dx, 0.77, dz)) { m in
                m.box(center: float3(dx, 0.77, dz), size: float3(0.6, 0.015, 0.07), rgb(0x1A1A1A))
                m.box(center: float3(dx, 0.77, dz), size: float3(0.07, 0.015, 0.6), rgb(0x1A1A1A))
            }
        }
    }

    static func buildDragon(_ b: inout MeshBuilder, _ v: UnitVisual) {
        let skin = v.skin, belly = v.armor, horn = rgb(0xE8DCC0)
        // body
        b.sphere(center: float3(0, 2.6, 0), radius: float3(1.05, 1.0, 2.2), rings: 5, segments: 9, skin)
        b.sphere(center: float3(0, 2.25, 0.2), radius: float3(0.85, 0.7, 1.8), rings: 4, segments: 8, belly)
        // spine ridges
        for i in 0..<6 {
            let z = 1.6 - Float(i) * 0.65
            b.cone(from: float3(0, 3.45 - abs(z) * 0.12, z), to: float3(0, 3.95 - abs(z) * 0.12, z - 0.25), radius: 0.14, segments: 4, horn * 0.85)
        }
        // neck + head
        var prev = float3(0, 3.0, 1.9)
        let neck = [float3(0, 3.6, 2.6), float3(0, 4.2, 3.2), float3(0, 4.5, 3.8)]
        for (i, p) in neck.enumerated() {
            b.cylinder(from: prev, to: p, r0: 0.6 - Float(i) * 0.12, r1: 0.5 - Float(i) * 0.12, segments: 7, skin)
            prev = p
        }
        b.box(translation(float3(0, 4.55, 4.35)) * rotationX(0.15) * scaling(float3(0.7, 0.55, 1.0)), skin)
        b.box(translation(float3(0, 4.3, 4.6)) * rotationX(0.35) * scaling(float3(0.55, 0.2, 0.9)), belly)
        b.cone(from: float3(-0.25, 4.85, 4.0), to: float3(-0.45, 5.2, 3.3), radius: 0.1, segments: 5, horn)
        b.cone(from: float3(0.25, 4.85, 4.0), to: float3(0.45, 5.2, 3.3), radius: 0.1, segments: 5, horn)
        let eye = v.glow == float3(0, 0, 0) ? rgb(0xFFD040) : v.glow
        b.glowing(3) { m in
            m.box(center: float3(-0.3, 4.7, 4.55), size: float3(0.08, 0.08, 0.12), eye)
            m.box(center: float3(0.3, 4.7, 4.55), size: float3(0.08, 0.08, 0.12), eye)
        }
        // tail
        prev = float3(0, 2.5, -2.0)
        let tail = [float3(0, 2.3, -3.2), float3(0, 2.1, -4.4), float3(0, 2.1, -5.6), float3(0, 2.3, -6.6)]
        for (i, p) in tail.enumerated() {
            b.cylinder(from: prev, to: p, r0: 0.55 - Float(i) * 0.12, r1: 0.45 - Float(i) * 0.12, segments: 6, skin)
            prev = p
        }
        b.box(translation(float3(0, 2.35, -6.9)) * rotationX(0.2) * scaling(float3(0.9, 0.08, 0.7)), belly)
        // tucked legs
        for side in [Float(-1), 1] {
            b.with(part: .mountFront, pivot: float3(side * 0.6, 2.2, 1.1)) { m in
                m.cylinder(from: float3(side * 0.6, 2.2, 1.1), to: float3(side * 0.7, 1.4, 1.5), r0: 0.24, r1: 0.16, segments: 6, skin)
            }
            b.with(part: .mountBack, pivot: float3(side * 0.7, 2.2, -1.1)) { m in
                m.cylinder(from: float3(side * 0.7, 2.2, -1.1), to: float3(side * 0.8, 1.3, -1.6), r0: 0.32, r1: 0.18, segments: 6, skin)
            }
        }
        // wings: bones + membrane
        for side in [Float(-1), 1] {
            let part: Part = side < 0 ? .leftWing : .rightWing
            let root = float3(side * 0.8, 3.3, 0.9)
            b.with(part: part, pivot: root) { m in
                let elbow = float3(side * 3.6, 4.4, 0.4)
                let tip = float3(side * 7.0, 3.9, -0.6)
                m.cylinder(from: root, to: elbow, r0: 0.2, r1: 0.14, segments: 6, skin)
                m.cylinder(from: elbow, to: tip, r0: 0.13, r1: 0.05, segments: 5, skin)
                let fingers = [float3(side * 5.6, 3.3, -2.0), float3(side * 3.8, 3.0, -2.4), float3(side * 1.8, 3.0, -1.8)]
                var last = tip
                for f in fingers {
                    m.cylinder(from: elbow, to: f, r0: 0.07, r1: 0.03, segments: 4, skin * 0.8)
                    m.tri(elbow, last, f, belly * 0.75)
                    last = f
                }
                m.tri(root, elbow, fingers[2], belly * 0.75)
                m.tri(root, fingers[2], float3(side * 0.8, 3.0, -1.2), belly * 0.7)
                m.cone(from: elbow, to: elbow + float3(side * 0.1, 0.5, 0.2), radius: 0.08, segments: 4, horn)
            }
        }
    }

    static func buildCatapult(_ b: inout MeshBuilder, _ v: UnitVisual) {
        let wood = v.mountColor
        b.box(center: float3(-0.65, 0.35, 0), size: float3(0.18, 0.18, 2.6), wood)
        b.box(center: float3(0.65, 0.35, 0), size: float3(0.18, 0.18, 2.6), wood)
        b.box(center: float3(0, 0.35, 0.9), size: float3(1.4, 0.15, 0.15), wood)
        b.box(center: float3(0, 0.35, -0.9), size: float3(1.4, 0.15, 0.15), wood)
        b.box(translation(float3(-0.6, 0.95, 0.45)) * rotationX(-0.35) * scaling(float3(0.15, 1.3, 0.15)), wood)
        b.box(translation(float3(0.6, 0.95, 0.45)) * rotationX(-0.35) * scaling(float3(0.15, 1.3, 0.15)), wood)
        b.tinted { m in m.box(center: float3(0, 1.5, 0.65), size: float3(1.3, 0.18, 0.18), float3(1, 1, 1)) }
        for sx in [Float(-0.75), 0.75] { for sz in [Float(-1.0), 1.0] {
            b.cylinder(from: float3(sx, 0.32, sz), to: float3(sx + (sx > 0 ? 0.1 : -0.1), 0.32, sz), r0: 0.32, r1: 0.32, segments: 9, rgb(0x4A3420))
        } }
        b.with(part: .siegeArm, pivot: float3(0, 0.5, -0.4)) { m in
            m.box(translation(float3(0, 0.62, 0.4)) * rotationX(-1.42) * scaling(float3(0.14, 1.8, 0.14)), wood)
            m.box(center: float3(0, 0.75, 1.25), size: float3(0.5, 0.12, 0.5), rgb(0x4A3420))
            m.sphere(center: float3(0, 0.95, 1.25), radius: float3(0.28, 0.28, 0.28), rings: 3, segments: 6, rgb(0x8A8580))
        }
        b.cylinder(from: float3(-0.6, 0.5, -0.4), to: float3(0.6, 0.5, -0.4), r0: 0.12, r1: 0.12, segments: 7, rgb(0x8A7A5A))
    }
}

// MARK: - Projectile & scenery meshes

enum PropMeshFactory {
    static func projectile(_ k: ProjectileKind) -> [MeshVertex] {
        var b = MeshBuilder()
        switch k {
        case .arrow:
            b.box(center: float3(0, 0, 0), size: float3(0.03, 0.03, 0.85), rgb(0x8A6A44))
            b.cone(from: float3(0, 0, 0.42), to: float3(0, 0, 0.56), radius: 0.035, segments: 4, rgb(0x707070))
            b.tinted(0.7) { m in m.box(center: float3(0, 0, -0.36), size: float3(0.01, 0.09, 0.14), float3(0.9, 0.9, 0.9)) }
        case .bolt:
            b.box(center: float3(0, 0, 0), size: float3(0.04, 0.04, 0.5), rgb(0x5A4A34))
            b.cone(from: float3(0, 0, 0.25), to: float3(0, 0, 0.36), radius: 0.045, segments: 4, rgb(0x606060))
        case .stone:
            b.sphere(center: .zero, radius: float3(0.07, 0.06, 0.07), rings: 3, segments: 5, rgb(0x8A8070))
        case .boulder:
            b.sphere(center: .zero, radius: float3(0.45, 0.4, 0.42), rings: 4, segments: 6, rgb(0x8A8580))
        case .cannonball:
            b.sphere(center: .zero, radius: float3(0.18, 0.18, 0.18), rings: 4, segments: 7, rgb(0x2A2A2C))
        case .bomb:
            b.sphere(center: .zero, radius: float3(0.13, 0.13, 0.13), rings: 3, segments: 6, rgb(0x1A1A1A))
            b.glowing(4) { m in m.box(center: float3(0, 0.15, 0), size: float3(0.04, 0.06, 0.04), rgb(0xFFB040)) }
        case .bullet:
            b.glowing(5) { m in m.box(center: .zero, size: float3(0.03, 0.03, 0.9), rgb(0xFFD070)) }
        case .fireball:
            b.glowing(6) { m in m.sphere(center: .zero, radius: float3(0.35, 0.35, 0.35), rings: 4, segments: 7, rgb(0xFF8A20)) }
        case .magic:
            b.glowing(6) { m in m.sphere(center: .zero, radius: float3(0.22, 0.22, 0.22), rings: 3, segments: 6, rgb(0x60FF80)) }
        case .shell:
            b.glowing(3) { m in m.cylinder(from: float3(0, 0, -0.3), to: float3(0, 0, 0.3), r0: 0.08, r1: 0.06, segments: 6, rgb(0xFFC060)) }
        case .laser:
            b.tinted { m in m.glowing(6) { mm in mm.box(center: .zero, size: float3(0.06, 0.06, 2.2), float3(1, 1, 1)) } }
        case .plasma:
            b.glowing(6) { m in m.sphere(center: .zero, radius: float3(0.3, 0.3, 0.3), rings: 4, segments: 7, rgb(0x50E0FF)) }
        case .rocket:
            b.cylinder(from: float3(0, 0, -0.45), to: float3(0, 0, 0.35), r0: 0.08, r1: 0.08, segments: 6, rgb(0x5A5E52))
            b.cone(from: float3(0, 0, 0.35), to: float3(0, 0, 0.6), radius: 0.08, segments: 6, rgb(0x3A3A3A))
            b.glowing(6) { m in m.sphere(center: float3(0, 0, -0.5), radius: float3(0.12, 0.12, 0.2), rings: 3, segments: 5, rgb(0xFFA040)) }
        }
        return b.verts
    }

    static func pine(_ variant: Int) -> [MeshVertex] {
        var b = MeshBuilder()
        let trunk = rgb(0x5A3E28)
        let green = variant == 1 ? rgb(0x2F5A35) : rgb(0x365F2E)
        b.cylinder(from: float3(0, 0, 0), to: float3(0, 1.6, 0), r0: 0.22, r1: 0.16, segments: 6, trunk)
        b.cylinder(from: float3(0, 1.2, 0), to: float3(0, 3.6, 0), r0: 1.7, r1: 0.0, segments: 8, green)
        b.cylinder(from: float3(0, 2.6, 0), to: float3(0, 4.8, 0), r0: 1.35, r1: 0.0, segments: 8, green * 1.1)
        b.cylinder(from: float3(0, 3.8, 0), to: float3(0, 5.9, 0), r0: 0.95, r1: 0.0, segments: 8, green * 1.2)
        return b.verts
    }

    static func snowPine() -> [MeshVertex] {
        var b = MeshBuilder()
        b.cylinder(from: float3(0, 0, 0), to: float3(0, 1.6, 0), r0: 0.22, r1: 0.16, segments: 6, rgb(0x4A3424))
        b.cylinder(from: float3(0, 1.2, 0), to: float3(0, 3.6, 0), r0: 1.7, r1: 0.0, segments: 8, rgb(0x2A4A36))
        b.cylinder(from: float3(0, 2.6, 0), to: float3(0, 4.8, 0), r0: 1.35, r1: 0.0, segments: 8, rgb(0xE8EEF2))
        b.cylinder(from: float3(0, 3.8, 0), to: float3(0, 5.9, 0), r0: 0.95, r1: 0.0, segments: 8, rgb(0xF4F8FA))
        return b.verts
    }

    static func oak() -> [MeshVertex] {
        var b = MeshBuilder()
        b.cylinder(from: float3(0, 0, 0), to: float3(0, 2.4, 0), r0: 0.3, r1: 0.22, segments: 6, rgb(0x5A4030))
        b.sphere(center: float3(0, 3.4, 0), radius: float3(1.8, 1.4, 1.8), rings: 4, segments: 8, rgb(0x4A7A30))
        b.sphere(center: float3(0.9, 3.0, 0.4), radius: float3(1.1, 0.9, 1.1), rings: 3, segments: 7, rgb(0x55883A))
        b.sphere(center: float3(-0.8, 3.2, -0.5), radius: float3(1.0, 0.9, 1.0), rings: 3, segments: 7, rgb(0x41702A))
        return b.verts
    }

    static func deadTree() -> [MeshVertex] {
        var b = MeshBuilder()
        let c = rgb(0x3A332E)
        b.cylinder(from: float3(0, 0, 0), to: float3(0.2, 3.8, 0), r0: 0.25, r1: 0.06, segments: 6, c)
        b.cylinder(from: float3(0.05, 1.8, 0), to: float3(1.2, 3.0, 0.3), r0: 0.1, r1: 0.02, segments: 5, c)
        b.cylinder(from: float3(0.1, 2.4, 0), to: float3(-1.0, 3.4, -0.4), r0: 0.08, r1: 0.02, segments: 5, c)
        b.cylinder(from: float3(0.15, 3.0, 0), to: float3(0.6, 4.0, -0.7), r0: 0.06, r1: 0.01, segments: 5, c)
        return b.verts
    }

    static func cactus() -> [MeshVertex] {
        var b = MeshBuilder()
        let c = rgb(0x5C8A45)
        b.cylinder(from: float3(0, 0, 0), to: float3(0, 3.0, 0), r0: 0.3, r1: 0.26, segments: 8, c)
        b.cylinder(from: float3(0, 1.3, 0), to: float3(0.8, 1.4, 0), r0: 0.18, r1: 0.18, segments: 6, c)
        b.cylinder(from: float3(0.8, 1.3, 0), to: float3(0.8, 2.3, 0), r0: 0.18, r1: 0.15, segments: 6, c)
        b.cylinder(from: float3(0, 1.8, 0), to: float3(-0.7, 1.9, 0), r0: 0.16, r1: 0.16, segments: 6, c)
        b.cylinder(from: float3(-0.7, 1.8, 0), to: float3(-0.7, 2.6, 0), r0: 0.16, r1: 0.13, segments: 6, c)
        return b.verts
    }

    static func rock(_ color: float3) -> [MeshVertex] {
        var b = MeshBuilder()
        b.sphere(center: float3(0, 0.3, 0), radius: float3(1.2, 0.9, 1.0), rings: 3, segments: 6, color)
        b.sphere(center: float3(0.7, 0.15, 0.4), radius: float3(0.6, 0.5, 0.6), rings: 3, segments: 5, color * 0.9)
        return b.verts
    }

    static func banner() -> [MeshVertex] {
        var b = MeshBuilder()
        b.cylinder(from: .zero, to: float3(0, 5, 0), r0: 0.07, r1: 0.05, segments: 5, rgb(0x5A4030))
        b.tinted { m in m.box(center: float3(0.55, 4.3, 0), size: float3(1.0, 1.2, 0.04), float3(1, 1, 1)) }
        return b.verts
    }
}
