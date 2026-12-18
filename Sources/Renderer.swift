import Foundation
import MetalKit
import simd

struct Uniforms {
    var viewProj = matrix_identity_float4x4
    var lightViewProj = matrix_identity_float4x4
    var invViewProj = matrix_identity_float4x4
    var cameraPos = float4(0, 0, 0, 0)
    var camRight = float4(1, 0, 0, 0)
    var camUp = float4(0, 1, 0, 0)
    var sunDir = float4(0, 1, 0, 1)
    var sunColor = float4(1, 1, 1, 1)
    var hemiSky = float4(0, 0, 0, 0)
    var hemiGround = float4(0, 0, 0, 0)
    var fogColor = float4(0, 0, 0, 0)
    var skyTop = float4(0, 0, 0, 0)
    var skyHorizon = float4(0, 0, 0, 0)
    var grassA = float4(0, 0, 0, 0)
    var grassB = float4(0, 0, 0, 0)
    var dirt = float4(0, 0, 0, 0)
    var rock = float4(0, 0, 0, 0)
    var accent = float4(0, 0, 0, 0)
    var team0 = float4(0, 0, 0, 0)
    var team1 = float4(0, 0, 0, 0)
    var params = float4(0, 0, 0, 0)
}

struct InstanceData {
    var posYaw: float4
    var anim: float4
    var extra: float4
    var motion: float4 = float4(0, 0, 0, 0)   // x = how much the unit is moving (0...1), y = per-soldier random seed
}

struct ParticleData {
    var posSize: float4
    var color: float4
    var extra: float4
}

let teamColors: [float3] = [rgb(0xC8322A), rgb(0x2F62C8)]

final class Renderer: NSObject, MTKViewDelegate {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let game: Game

    private var meshPipeline: MTLRenderPipelineState!
    private var meshShadowPipeline: MTLRenderPipelineState!
    private var terrainPipeline: MTLRenderPipelineState!
    private var terrainShadowPipeline: MTLRenderPipelineState!
    private var skyPipeline: MTLRenderPipelineState!
    private var particlePipeline: MTLRenderPipelineState!
    private var grassPipeline: MTLRenderPipelineState!
    private var prefilterPipeline: MTLRenderPipelineState!
    private var downPipeline: MTLRenderPipelineState!
    private var upPipeline: MTLRenderPipelineState!
    private var compositePipeline: MTLRenderPipelineState!
    private var linearSampler: MTLSamplerState!
    private var heightTexture: MTLTexture!
    private var hdrMSAA: MTLTexture?
    private var depthMSAA: MTLTexture?
    private var hdrResolved: MTLTexture?
    private var bloomMips: [MTLTexture] = []
    private var targetSize = CGSize.zero
    private let hdrFormat: MTLPixelFormat = .rgba16Float
    private let msaa = 4
    private var depthWrite: MTLDepthStencilState!
    private var depthRead: MTLDepthStencilState!
    private var depthAlways: MTLDepthStencilState!
    private var shadowSampler: MTLSamplerState!
    private var shadowMap: MTLTexture!
    private let shadowSize = 4096

    // meshes
    private var meshBuffer: MTLBuffer!
    private var meshRanges: [(start: Int, count: Int)] = []
    private var projectileMeshBase = 0
    private var propBase = 0
    enum Prop: Int, CaseIterable { case pine0, pine1, snowPine, oak, deadTree, cactus, rockGray, rockSand, rockDark, rockSnow, banner }

    // terrain
    private var terrainVB: MTLBuffer!
    private var terrainIB: MTLBuffer!
    private var terrainIndexCount = 0
    private weak var builtTerrain: Terrain?

    // per-frame
    private let framesInFlight = 3
    private var frameIndex = 0
    private let semaphore: DispatchSemaphore
    private var instanceBuffers: [MTLBuffer] = []
    private var particleBuffers: [MTLBuffer] = []
    private var uniformBuffers: [MTLBuffer] = []
    private let maxInstances = 90000
    private let maxParticles = 50000
    private var buckets: [[InstanceData]] = []
    private var lastTime = CACurrentMediaTime()
    private var fpsAccum: Double = 0
    private var fpsFrames = 0

    var loadError: String?

    init?(view: MTKView, game: Game) {
        guard let dev = view.device ?? MTLCreateSystemDefaultDevice(), let q = dev.makeCommandQueue() else { return nil }
        device = dev
        queue = q
        self.game = game
        // Start at 0 and signal up, so the semaphore's "original value" is 0 and it can be
        // disposed safely even while frames are still in flight when the window closes.
        semaphore = DispatchSemaphore(value: 0)
        for _ in 0..<framesInFlight { semaphore.signal() }
        super.init()

        view.device = dev
        view.colorPixelFormat = .bgra8Unorm_srgb
        view.depthStencilPixelFormat = .invalid
        view.sampleCount = 1
        view.framebufferOnly = true
        view.clearColor = MTLClearColor(red: 0.5, green: 0.6, blue: 0.7, alpha: 1)
        view.preferredFramesPerSecond = 120

        do { try buildPipelines(view) } catch {
            loadError = "\(error)"
            NSLog("Warhost pipeline error: \(error)")
            return nil
        }
        buildMeshes()
        for _ in 0..<framesInFlight {
            instanceBuffers.append(dev.makeBuffer(length: maxInstances * MemoryLayout<InstanceData>.stride, options: .storageModeShared)!)
            particleBuffers.append(dev.makeBuffer(length: maxParticles * MemoryLayout<ParticleData>.stride, options: .storageModeShared)!)
            uniformBuffers.append(dev.makeBuffer(length: MemoryLayout<Uniforms>.stride, options: .storageModeShared)!)
        }
    }

    // MARK: - Setup

    private func loadShaderSource() throws -> String {
        if let url = Bundle.main.url(forResource: "Shaders", withExtension: "metal") {
            return try String(contentsOf: url)
        }
        // running unbundled from the build folder
        let exe = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        for candidate in [exe.appendingPathComponent("../Resources/Shaders.metal"), exe.appendingPathComponent("../../Resources/Shaders.metal")] {
            if FileManager.default.fileExists(atPath: candidate.path) { return try String(contentsOf: candidate) }
        }
        throw NSError(domain: "Warhost", code: 1, userInfo: [NSLocalizedDescriptionKey: "Shaders.metal not found"])
    }

    private func buildPipelines(_ view: MTKView) throws {
        let lib = try device.makeLibrary(source: try loadShaderSource(), options: nil)
        func fn(_ n: String) -> MTLFunction { lib.makeFunction(name: n)! }

        func colorDesc(_ v: String, _ f: String) -> MTLRenderPipelineDescriptor {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = fn(v)
            d.fragmentFunction = fn(f)
            d.colorAttachments[0].pixelFormat = hdrFormat
            d.depthAttachmentPixelFormat = .depth32Float
            d.sampleCount = msaa
            return d
        }
        func postDesc(_ f: String, format: MTLPixelFormat) -> MTLRenderPipelineDescriptor {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = fn("fullscreen_vertex")
            d.fragmentFunction = fn(f)
            d.colorAttachments[0].pixelFormat = format
            return d
        }
        grassPipeline = try device.makeRenderPipelineState(descriptor: colorDesc("grass_vertex", "grass_fragment"))
        prefilterPipeline = try device.makeRenderPipelineState(descriptor: postDesc("bloom_prefilter", format: hdrFormat))
        downPipeline = try device.makeRenderPipelineState(descriptor: postDesc("bloom_down", format: hdrFormat))
        let up = postDesc("bloom_up", format: hdrFormat)
        up.colorAttachments[0].isBlendingEnabled = true
        up.colorAttachments[0].sourceRGBBlendFactor = .one
        up.colorAttachments[0].destinationRGBBlendFactor = .one
        up.colorAttachments[0].sourceAlphaBlendFactor = .one
        up.colorAttachments[0].destinationAlphaBlendFactor = .one
        upPipeline = try device.makeRenderPipelineState(descriptor: up)
        compositePipeline = try device.makeRenderPipelineState(descriptor: postDesc("composite_fragment", format: view.colorPixelFormat))
        let ls = MTLSamplerDescriptor()
        ls.minFilter = .linear
        ls.magFilter = .linear
        ls.sAddressMode = .clampToEdge
        ls.tAddressMode = .clampToEdge
        linearSampler = device.makeSamplerState(descriptor: ls)
        func shadowDesc(_ v: String) -> MTLRenderPipelineDescriptor {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = fn(v)
            d.fragmentFunction = nil
            d.depthAttachmentPixelFormat = .depth32Float
            return d
        }

        meshPipeline = try device.makeRenderPipelineState(descriptor: colorDesc("mesh_vertex", "mesh_fragment"))
        terrainPipeline = try device.makeRenderPipelineState(descriptor: colorDesc("terrain_vertex", "terrain_fragment"))
        skyPipeline = try device.makeRenderPipelineState(descriptor: colorDesc("sky_vertex", "sky_fragment"))
        let pd = colorDesc("particle_vertex", "particle_fragment")
        pd.colorAttachments[0].isBlendingEnabled = true
        pd.colorAttachments[0].sourceRGBBlendFactor = .one
        pd.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        pd.colorAttachments[0].sourceAlphaBlendFactor = .one
        pd.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        particlePipeline = try device.makeRenderPipelineState(descriptor: pd)
        meshShadowPipeline = try device.makeRenderPipelineState(descriptor: shadowDesc("mesh_shadow_vertex"))
        terrainShadowPipeline = try device.makeRenderPipelineState(descriptor: shadowDesc("terrain_shadow_vertex"))

        let dw = MTLDepthStencilDescriptor()
        dw.depthCompareFunction = .less
        dw.isDepthWriteEnabled = true
        depthWrite = device.makeDepthStencilState(descriptor: dw)
        let dr = MTLDepthStencilDescriptor()
        dr.depthCompareFunction = .less
        dr.isDepthWriteEnabled = false
        depthRead = device.makeDepthStencilState(descriptor: dr)
        let da = MTLDepthStencilDescriptor()
        da.depthCompareFunction = .always
        da.isDepthWriteEnabled = false
        depthAlways = device.makeDepthStencilState(descriptor: da)

        let sd = MTLSamplerDescriptor()
        sd.minFilter = .linear
        sd.magFilter = .linear
        sd.sAddressMode = .clampToEdge
        sd.tAddressMode = .clampToEdge
        sd.compareFunction = .lessEqual
        shadowSampler = device.makeSamplerState(descriptor: sd)

        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: shadowSize, height: shadowSize, mipmapped: false)
        td.usage = [.renderTarget, .shaderRead]
        td.storageMode = .private
        shadowMap = device.makeTexture(descriptor: td)
    }

    private func buildMeshes() {
        var all: [MeshVertex] = []
        func add(_ v: [MeshVertex]) {
            meshRanges.append((all.count, v.count))
            all += v
        }
        for t in UnitCatalog.all { add(UnitMeshFactory.build(t)) }
        projectileMeshBase = meshRanges.count
        for k in ProjectileKind.allCases { add(PropMeshFactory.projectile(k)) }
        propBase = meshRanges.count
        for p in Prop.allCases {
            switch p {
            case .pine0: add(PropMeshFactory.pine(0))
            case .pine1: add(PropMeshFactory.pine(1))
            case .snowPine: add(PropMeshFactory.snowPine())
            case .oak: add(PropMeshFactory.oak())
            case .deadTree: add(PropMeshFactory.deadTree())
            case .cactus: add(PropMeshFactory.cactus())
            case .rockGray: add(PropMeshFactory.rock(rgb(0x7D7A74)))
            case .rockSand: add(PropMeshFactory.rock(rgb(0xB08A5E)))
            case .rockDark: add(PropMeshFactory.rock(rgb(0x3A3634)))
            case .rockSnow: add(PropMeshFactory.rock(rgb(0x8C929A)))
            case .banner: add(PropMeshFactory.banner())
            }
        }
        meshBuffer = device.makeBuffer(bytes: all, length: all.count * MemoryLayout<MeshVertex>.stride, options: .storageModeShared)
        buckets = Array(repeating: [], count: meshRanges.count)
    }

    private func ensureTerrain() {
        let t = game.terrain
        if builtTerrain === t { return }
        builtTerrain = t
        terrainVB = device.makeBuffer(bytes: t.vertices, length: t.vertices.count * MemoryLayout<TerrainVertex>.stride, options: .storageModeShared)
        terrainIB = device.makeBuffer(bytes: t.indices, length: t.indices.count * 4, options: .storageModeShared)
        terrainIndexCount = t.indices.count
        let hd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: Terrain.res, height: Terrain.res, mipmapped: false)
        hd.usage = .shaderRead
        heightTexture = device.makeTexture(descriptor: hd)
        t.heights.withUnsafeBytes { raw in
            heightTexture.replace(region: MTLRegionMake2D(0, 0, Terrain.res, Terrain.res), mipmapLevel: 0, withBytes: raw.baseAddress!, bytesPerRow: Terrain.res * 4)
        }
        let base = propBase
        let rock: Int
        switch t.style {
        case .dunes: rock = Prop.rockSand.rawValue
        case .ashen: rock = Prop.rockDark.rawValue
        case .frost: rock = Prop.rockSnow.rawValue
        default: rock = Prop.rockGray.rawValue
        }
        t.scatterDecor(meshFor: { style, rng in
            switch style {
            case .vale: return base + (rng.float() < 0.35 ? Prop.oak.rawValue : (rng.float() < 0.5 ? Prop.pine0.rawValue : Prop.pine1.rawValue))
            case .highlands: return base + (rng.float() < 0.5 ? Prop.pine0.rawValue : Prop.pine1.rawValue)
            case .dunes: return base + Prop.cactus.rawValue
            case .frost: return base + (rng.float() < 0.7 ? Prop.snowPine.rawValue : Prop.pine1.rawValue)
            case .ashen: return base + Prop.deadTree.rawValue
            }
        }, rockMesh: base + rock, bannerMesh: base + Prop.banner.rawValue)
    }

    // MARK: - Frame

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = Float(now - lastTime)
        lastTime = now
        fpsAccum += Double(dt); fpsFrames += 1
        if fpsAccum > 0.5 {
            game.state?.fps = Int(Double(fpsFrames) / fpsAccum)
            fpsAccum = 0; fpsFrames = 0
        }

        game.viewSize = view.bounds.size
        game.update(realDt: dt)
        game.state?.refreshCounts(force: false)
        ensureTerrain()

        semaphore.wait()
        frameIndex = (frameIndex + 1) % framesInFlight

        let uniforms = buildUniforms(view)
        uniformBuffers[frameIndex].contents().storeBytes(of: uniforms, as: Uniforms.self)
        let draws = fillInstances()
        let particleCount = fillParticles()

        guard let cmd = queue.makeCommandBuffer() else { semaphore.signal(); return }
        cmd.addCompletedHandler { [weak self] _ in self?.semaphore.signal() }

        // --- shadow pass
        let sp = MTLRenderPassDescriptor()
        sp.depthAttachment.texture = shadowMap
        sp.depthAttachment.loadAction = .clear
        sp.depthAttachment.storeAction = .store
        sp.depthAttachment.clearDepth = 1
        if let enc = cmd.makeRenderCommandEncoder(descriptor: sp) {
            enc.setDepthStencilState(depthWrite)
            enc.setDepthBias(1.5, slopeScale: 2.5, clamp: 0.02)
            enc.setCullMode(.none)
            enc.setRenderPipelineState(terrainShadowPipeline)
            enc.setVertexBuffer(terrainVB, offset: 0, index: 0)
            enc.setVertexBuffer(uniformBuffers[frameIndex], offset: 0, index: 2)
            enc.drawIndexedPrimitives(type: .triangle, indexCount: terrainIndexCount, indexType: .uint32, indexBuffer: terrainIB, indexBufferOffset: 0)
            enc.setRenderPipelineState(meshShadowPipeline)
            encodeMeshes(enc, draws)
            enc.endEncoding()
        }

        // --- main pass (HDR, multisampled)
        ensureTargets(view.drawableSize)
        guard let hdrMSAA = hdrMSAA, let depthMSAA = depthMSAA, let hdrResolved = hdrResolved else { cmd.commit(); return }
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = hdrMSAA
        rp.colorAttachments[0].resolveTexture = hdrResolved
        rp.colorAttachments[0].loadAction = .clear
        rp.colorAttachments[0].storeAction = .multisampleResolve
        rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        rp.depthAttachment.texture = depthMSAA
        rp.depthAttachment.loadAction = .clear
        rp.depthAttachment.storeAction = .dontCare
        rp.depthAttachment.clearDepth = 1
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: rp) else { cmd.commit(); return }
        enc.setVertexBuffer(uniformBuffers[frameIndex], offset: 0, index: 2)
        enc.setFragmentBuffer(uniformBuffers[frameIndex], offset: 0, index: 0)
        enc.setFragmentTexture(shadowMap, index: 0)
        enc.setFragmentSamplerState(shadowSampler, index: 0)

        enc.setDepthStencilState(depthAlways)
        enc.setRenderPipelineState(skyPipeline)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        enc.setDepthStencilState(depthWrite)
        enc.setFrontFacing(.counterClockwise)
        enc.setCullMode(.back)
        enc.setRenderPipelineState(terrainPipeline)
        enc.setVertexBuffer(terrainVB, offset: 0, index: 0)
        enc.drawIndexedPrimitives(type: .triangle, indexCount: terrainIndexCount, indexType: .uint32, indexBuffer: terrainIB, indexBufferOffset: 0)

        enc.setCullMode(.none)
        enc.setRenderPipelineState(meshPipeline)
        encodeMeshes(enc, draws)

        encodeGrass(enc)

        if particleCount > 0 {
            enc.setDepthStencilState(depthRead)
            enc.setRenderPipelineState(particlePipeline)
            enc.setVertexBuffer(particleBuffers[frameIndex], offset: 0, index: 1)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: particleCount)
        }
        enc.endEncoding()

        encodeBloom(cmd, source: hdrResolved)

        // --- composite to the screen
        guard let drawable = view.currentDrawable, let screenRP = view.currentRenderPassDescriptor else { cmd.commit(); return }
        screenRP.colorAttachments[0].loadAction = .dontCare
        if let ce = cmd.makeRenderCommandEncoder(descriptor: screenRP) {
            ce.setRenderPipelineState(compositePipeline)
            ce.setFragmentTexture(hdrResolved, index: 0)
            ce.setFragmentTexture(bloomMips.first ?? hdrResolved, index: 1)
            ce.setFragmentSamplerState(linearSampler, index: 0)
            var post = float4(0.55, 1.0, 1.12, 0.85)
            ce.setFragmentBytes(&post, length: 16, index: 0)
            ce.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            ce.endEncoding()
        }
        cmd.present(drawable)
        cmd.commit()
    }

    private func ensureTargets(_ size: CGSize) {
        if size == targetSize && hdrMSAA != nil { return }
        targetSize = size
        let w = max(Int(size.width), 8), h = max(Int(size.height), 8)
        let md = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: hdrFormat, width: w, height: h, mipmapped: false)
        md.textureType = .type2DMultisample
        md.sampleCount = msaa
        md.usage = .renderTarget
        md.storageMode = .private
        hdrMSAA = device.makeTexture(descriptor: md)
        let dd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: w, height: h, mipmapped: false)
        dd.textureType = .type2DMultisample
        dd.sampleCount = msaa
        dd.usage = .renderTarget
        dd.storageMode = .private
        depthMSAA = device.makeTexture(descriptor: dd)
        let rd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: hdrFormat, width: w, height: h, mipmapped: false)
        rd.usage = [.renderTarget, .shaderRead]
        rd.storageMode = .private
        hdrResolved = device.makeTexture(descriptor: rd)
        bloomMips.removeAll()
        var bw = w / 2, bh = h / 2
        for _ in 0..<6 {
            if bw < 4 || bh < 4 { break }
            let bd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: hdrFormat, width: bw, height: bh, mipmapped: false)
            bd.usage = [.renderTarget, .shaderRead]
            bd.storageMode = .private
            bloomMips.append(device.makeTexture(descriptor: bd)!)
            bw /= 2; bh /= 2
        }
    }

    private func postPass(_ cmd: MTLCommandBuffer, target: MTLTexture, load: Bool, pipeline: MTLRenderPipelineState, source: MTLTexture, params: float4) {
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = target
        rp.colorAttachments[0].loadAction = load ? .load : .dontCare
        rp.colorAttachments[0].storeAction = .store
        guard let e = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
        e.setRenderPipelineState(pipeline)
        e.setFragmentTexture(source, index: 0)
        e.setFragmentSamplerState(linearSampler, index: 0)
        var p = params
        e.setFragmentBytes(&p, length: 16, index: 0)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
    }

    private func encodeBloom(_ cmd: MTLCommandBuffer, source: MTLTexture) {
        guard !bloomMips.isEmpty else { return }
        func texel(_ t: MTLTexture) -> float2 { float2(1 / Float(t.width), 1 / Float(t.height)) }
        let ts = texel(source)
        postPass(cmd, target: bloomMips[0], load: false, pipeline: prefilterPipeline, source: source, params: float4(ts.x, ts.y, 1.1, 0))
        for i in 1..<bloomMips.count {
            let t = texel(bloomMips[i - 1])
            postPass(cmd, target: bloomMips[i], load: false, pipeline: downPipeline, source: bloomMips[i - 1], params: float4(t.x, t.y, 0, 0))
        }
        var i = bloomMips.count - 1
        while i > 0 {
            let t = texel(bloomMips[i])
            postPass(cmd, target: bloomMips[i - 1], load: true, pipeline: upPipeline, source: bloomMips[i], params: float4(t.x, t.y, 0, 0))
            i -= 1
        }
    }

    private struct GrassParams {
        var origin: float4
        var terrain: float4
        var tint: float4
    }

    private func encodeGrass(_ enc: MTLRenderCommandEncoder) {
        let style = game.terrain.style
        let density: Float
        let tint: float3
        let height: Float
        switch style {
        case .vale: density = 0.95; tint = rgb(0x8FB04A); height = 0.42
        case .highlands: density = 0.8; tint = rgb(0xA09A5A); height = 0.4
        case .dunes: density = 0.12; tint = rgb(0xC8B070); height = 0.5
        case .frost: density = 0.12; tint = rgb(0x9AA890); height = 0.35
        case .ashen: return
        }
        if game.camera.distance > 220 || heightTexture == nil { return }
        let spacing: Float = 0.3
        let n: Float = 340
        let c = game.camera.target
        let half = n * spacing * 0.5
        let ox = floorf((c.x - half) / spacing) * spacing
        let oz = floorf((c.z - half) / spacing) * spacing
        var gp = GrassParams(origin: float4(ox, spacing, oz, n),
                             terrain: float4(Terrain.size, Float(Terrain.res), density, Float(style.rawValue)),
                             tint: float4(tint.x, tint.y, tint.z, height))
        enc.setRenderPipelineState(grassPipeline)
        enc.setDepthStencilState(depthWrite)
        enc.setVertexBytes(&gp, length: MemoryLayout<GrassParams>.stride, index: 3)
        enc.setVertexTexture(heightTexture, index: 0)
        enc.setVertexSamplerState(linearSampler, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 9, instanceCount: Int(n * n))
    }

    private func encodeMeshes(_ enc: MTLRenderCommandEncoder, _ draws: [(mesh: Int, offset: Int, count: Int)]) {
        enc.setVertexBuffer(meshBuffer, offset: 0, index: 0)
        for d in draws {
            let r = meshRanges[d.mesh]
            enc.setVertexBuffer(instanceBuffers[frameIndex], offset: d.offset * MemoryLayout<InstanceData>.stride, index: 1)
            enc.drawPrimitives(type: .triangle, vertexStart: r.start, vertexCount: r.count, instanceCount: d.count)
        }
    }

    private func buildUniforms(_ view: MTKView) -> Uniforms {
        let size = view.drawableSize
        let aspect = Float(size.width / max(size.height, 1))
        let eye = game.eye
        let target = game.camera.target
        let view4 = lookAtRH(eye: eye, center: target, up: float3(0, 1, 0))
        let proj = perspectiveRH(fovy: 0.85, aspect: aspect, near: 0.5, far: 2500)
        let vp = proj * view4
        game.viewProj = vp
        game.invViewProj = vp.inverse

        let look = game.terrain.style.look
        let sun = look.sunDir
        let extent = clampf(game.camera.distance * 1.15, 35, 260)
        let center = target
        let lightView = lookAtRH(eye: center + sun * 400, center: center, up: abs(sun.y) > 0.98 ? float3(0, 0, 1) : float3(0, 1, 0))
        let lightProj = orthographicRH(left: -extent, right: extent, bottom: -extent, top: extent, near: 1, far: 900)

        var u = Uniforms()
        u.viewProj = vp
        u.lightViewProj = lightProj * lightView
        u.invViewProj = vp.inverse
        u.cameraPos = float4(eye.x, eye.y, eye.z, game.battle.time + Float(CACurrentMediaTime().truncatingRemainder(dividingBy: 1000)))
        let fwd = simd_normalize(target - eye)
        let right = simd_normalize(simd_cross(fwd, float3(0, 1, 0)))
        let up = simd_cross(right, fwd)
        u.camRight = float4(right.x, right.y, right.z, 0)
        u.camUp = float4(up.x, up.y, up.z, 0)
        u.sunDir = float4(sun.x, sun.y, sun.z, look.sunIntensity)
        func f4(_ v: float3, _ w: Float = 0) -> float4 { float4(v.x, v.y, v.z, w) }
        u.sunColor = f4(look.sunColor)
        u.hemiSky = f4(look.hemiSky)
        u.hemiGround = f4(look.hemiGround)
        u.fogColor = f4(look.fog, look.fogDensity * 0.55)
        u.skyTop = f4(look.skyTop)
        u.skyHorizon = f4(look.skyHorizon)
        u.grassA = f4(look.grassA)
        u.grassB = f4(look.grassB)
        u.dirt = f4(look.dirt)
        u.rock = f4(look.rock)
        u.accent = f4(look.accent)
        u.team0 = f4(teamColors[0])
        u.team1 = f4(teamColors[1])
        u.params = float4(1 / Float(shadowSize), Float(game.terrain.style.rawValue), Terrain.battleHalf, 0)
        return u
    }

    private func fillInstances() -> [(mesh: Int, offset: Int, count: Int)] {
        for i in 0..<buckets.count { buckets[i].removeAll(keepingCapacity: true) }
        let b = game.battle
        let terrain = game.terrain
        let types = b.types
        for i in 0..<b.count {
            let k = Int(b.kind[i])
            let x = b.px[i], z = b.pz[i]
            let y = terrain.height(x, z) + b.alt[i]
            let alive = b.alive[i]
            let at = b.attackT[i]
            let atkDur: Float = types[k].visual.body == .humanoid ? 0.45 : 0.9
            let atk: Float = (alive && at >= 0 && at < atkDur) ? at / atkDur : -1
            let death: Float = alive ? 0 : min(b.deathT[i] / 0.7, 1)
            let siegeFlag: Float = types[k].visual.body == .catapult ? 1 : 0
            let seed = fractf(sinf(Float(i) * 12.9898 + Float(k) * 4.1414) * 43758.547)
            let humanoid = types[k].visual.body == .humanoid
            let sizeVar: Float = humanoid ? 0.94 + seed * 0.12 : 1
            let moving = alive ? clampf(b.speedNow[i] / max(b.stats[k].speed * 0.5, 0.5), 0, 1) : 0
            buckets[k].append(InstanceData(posYaw: float4(x, y, z, b.facing[i]),
                                           anim: float4(b.walk[i], atk, death, Float(b.team[i])),
                                           extra: float4(sizeVar, 0, b.flash[i], siegeFlag),
                                           motion: float4(moving, seed, 0, 0)))
        }
        for p in b.projectiles {
            let hv = simd_length(float2(p.vel.x, p.vel.z))
            let yaw = atan2f(p.vel.x, p.vel.z)
            let pitch = atan2f(-p.vel.y, max(hv, 0.001))
            buckets[projectileMeshBase + p.kind.rawValue].append(
                InstanceData(posYaw: float4(p.pos.x, p.pos.y, p.pos.z, yaw), anim: float4(0, -1, 0, Float(p.team)), extra: float4(1, pitch, 0, 0)))
        }
        for s in b.stuck {
            let dir = float3(sinf(s.yaw) * cosf(s.pitch), -sinf(s.pitch), cosf(s.yaw) * cosf(s.pitch))
            let pos = s.pos - dir * (s.kind == .arrow ? 0.2 : 0.1)
            buckets[projectileMeshBase + s.kind.rawValue].append(
                InstanceData(posYaw: float4(pos.x, pos.y, pos.z, s.yaw), anim: float4(0, -1, 0, -1), extra: float4(1, s.pitch, 0, 0)))
        }
        for d in terrain.decor {
            buckets[d.mesh].append(InstanceData(posYaw: float4(d.position.x, d.position.y, d.position.z, d.yaw), anim: float4(0, -1, 0, -1), extra: float4(d.scale, 0, 0, 0)))
        }

        var draws: [(mesh: Int, offset: Int, count: Int)] = []
        let ptr = instanceBuffers[frameIndex].contents().bindMemory(to: InstanceData.self, capacity: maxInstances)
        var offset = 0
        for m in 0..<buckets.count {
            let n = min(buckets[m].count, maxInstances - offset)
            if n <= 0 { continue }
            buckets[m].withUnsafeBufferPointer { src in
                (ptr + offset).assign(from: src.baseAddress!, count: n)
            }
            draws.append((m, offset, n))
            offset += n
        }
        return draws
    }

    private func fillParticles() -> Int {
        let ptr = particleBuffers[frameIndex].contents().bindMemory(to: ParticleData.self, capacity: maxParticles)
        var n = 0
        for p in game.battle.particles {
            if n >= maxParticles { break }
            let t = p.life / p.maxLife
            let fade: Float = p.additive > 0.5 ? (1 - t) : min(1, (1 - t) * 2.5)
            ptr[n] = ParticleData(posSize: float4(p.pos.x, p.pos.y, p.pos.z, p.size),
                                  color: float4(p.color.x, p.color.y, p.color.z, p.color.w * fade),
                                  extra: float4(p.additive, 0, 0, 0))
            n += 1
        }
        // placement preview
        if let st = game.state, let hover = game.hoverPoint, !st.mouseInsideIsOrbiting {
            let terrain = game.terrain
            if st.tool == .place {
                let c = teamColors[st.selectedTeam]
                let slots = game.formationSlots(at: hover, kind: st.selectedUnit, team: st.selectedTeam, count: Int(st.formationCount), columns: Int(st.formationColumns))
                for s in slots where n < maxParticles {
                    let y = terrain.height(s.x, s.y) + 0.25
                    ptr[n] = ParticleData(posSize: float4(s.x, y, s.y, 0.3), color: float4(c.x, c.y, c.z, 0.9), extra: float4(1, 0, 0, 0))
                    n += 1
                }
            } else {
                let r = Float(st.eraseRadius)
                let segs = 64
                for i in 0..<segs where n < maxParticles {
                    let a = Float(i) / Float(segs) * 2 * .pi
                    let x = hover.x + cosf(a) * r, z = hover.z + sinf(a) * r
                    ptr[n] = ParticleData(posSize: float4(x, terrain.height(x, z) + 0.3, z, 0.35), color: float4(1, 0.9, 0.3, 1), extra: float4(1, 0, 0, 0))
                    n += 1
                }
            }
        }
        return n
    }
}
