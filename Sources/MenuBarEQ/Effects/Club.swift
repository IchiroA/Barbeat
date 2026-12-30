// Part of Barbeat, by Ichiro Ashihara (@IchiroA). MIT License.
import Foundation
import Metal
import simd

/// The Club: a room full of people who each dance their own way, lit and filmed by the music.
/// `ClubCrowd` moves the people, `ClubLights` runs the lights, `ClubDirector` picks the camera; this draws it.
final class ClubEffect: StageEffect {
    /// One rounded piece of a body (or a box of the room): from a to b, thick at each end.
    struct Limb {
        var a: SIMD4<Float>          // w: thickness there
        var b: SIMD4<Float>
        /// Which way is sideways, and how much wider than deep it is.
        var side: SIMD4<Float>
        /// Clothing or skin color; w: 1 = a little shiny, 2 = a skirt (cut straight at b instead of rounded).
        var color: SIMD4<Float>
    }

    private struct Scene {
        var matrix = matrix_identity_float4x4
        var eye = SIMD4<Float>()
        var haze = SIMD4<Float>()           // color, thickness
        var colorA = SIMD4<Float>()
        var colorB = SIMD4<Float>()
        var time: Float = 0
        var beat: Float = 0
        var energy: Float = 0
        var flash: Float = 0
        var section: Float = 0
        var presence: Float = 0
        var aspect: Float = 1
        /// What the LED wall shows.
        var wall: Float = 0
        /// The podiums' tops (y).
        var more = SIMD4<Float>()
    }

    private static let slots = 3
    private static let rings = 8, around = 12
    private static let mostLines = 2000

    private let device: MTLDevice
    private let bodies: ClubBodies
    private let person: MTLRenderPipelineState
    private let hair: MTLRenderPipelineState
    private let limb: MTLRenderPipelineState
    private let room: MTLRenderPipelineState
    private let beams: MTLRenderPipelineState
    private let glows: MTLRenderPipelineState
    private let fog: MTLRenderPipelineState
    private let sheets: MTLRenderPipelineState
    private let mirrors: MTLRenderPipelineState
    private let solid: MTLDepthStencilState
    private let light: MTLDepthStencilState
    private let mesh: MTLBuffer
    private let meshCount: Int
    private let limbBuffers: [MTLBuffer]
    private let boneBuffers: [MTLBuffer]
    private let whoBuffers: [MTLBuffer]
    /// Who's drawn as what: per item and level of detail.
    private var bins: [[UInt32]]
    private let lineBuffers: [MTLBuffer]
    private let sheetBuffers: [MTLBuffer]
    private let puffBuffers: [MTLBuffer]
    private let bandBuffers: [MTLBuffer]
    private var slot = 0
    /// Where the camera was a frame ago.
    private var lastEye = SIMD3<Float>(0, 1.8, 1)
    /// Never more frames in the works than there are buffers.
    private let free = DispatchSemaphore(value: ClubEffect.slots)
    private var color: MTLTexture?
    private var depth: MTLTexture?

    let crowd = ClubCrowd()
    let lights = ClubLights()
    let director = ClubDirector()
    /// Everyone's skin, top, bottoms, shoes and hair colors, picked once.
    private let looks: MTLBuffer

    init?(device: MTLDevice) {
        self.device = device
        guard let bodies = ClubBodies(device: device) else {
            print("Barbeat: the Club has no Bodies.bin")
            return nil
        }
        self.bodies = bodies
        bins = Array(repeating: [], count: bodies.items.count * ClubBodies.levels)
        do {
            let library = try device.makeLibrary(source: ClubShaders.source, options: nil)
            func pipeline(_ name: String, adds: Bool, covers: Bool = false) throws -> MTLRenderPipelineState {
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = library.makeFunction(name: name + "_vertex")
                d.fragmentFunction = library.makeFunction(name: name + "_fragment")
                d.colorAttachments[0].pixelFormat = EffectStage.format
                d.depthAttachmentPixelFormat = .depth32Float
                d.rasterSampleCount = 4
                if adds || covers {
                    d.colorAttachments[0].isBlendingEnabled = true
                    d.colorAttachments[0].sourceRGBBlendFactor = .one
                    d.colorAttachments[0].destinationRGBBlendFactor = covers ? .oneMinusSourceAlpha : .one
                    d.colorAttachments[0].sourceAlphaBlendFactor = .zero
                    d.colorAttachments[0].destinationAlphaBlendFactor = .one
                }
                return try device.makeRenderPipelineState(descriptor: d)
            }
            limb = try pipeline("body", adds: false)
            person = try pipeline("person", adds: false)
            hair = try pipeline("hair", adds: false)
            room = try pipeline("room", adds: false)
            beams = try pipeline("beam", adds: true)
            glows = try pipeline("line", adds: true)
            sheets = try pipeline("sheet", adds: true)
            mirrors = try pipeline("mirror", adds: false)
            fog = try pipeline("fog", adds: false, covers: true)
        } catch {
            print("Barbeat: the Club failed to start: \(error)")
            return nil
        }
        func depthState(writes: Bool) -> MTLDepthStencilState? {
            let d = MTLDepthStencilDescriptor()
            d.depthCompareFunction = .lessEqual
            d.isDepthWriteEnabled = writes
            return device.makeDepthStencilState(descriptor: d)
        }
        // A capsule as a grid of rings; the shader places its points.
        var indices: [UInt16] = []
        let row = Self.around + 1
        for r in 0..<(Self.rings - 1) {
            for s in 0..<Self.around {
                let i = UInt16(r * row + s), j = UInt16((r + 1) * row + s)
                indices += [i, j, i + 1, i + 1, j, j + 1]
            }
        }
        meshCount = indices.count
        let people = ClubCrowd.all
        func buffers(_ bytes: Int) -> [MTLBuffer] {
            (0..<Self.slots).compactMap { _ in device.makeBuffer(length: bytes, options: .storageModeShared) }
        }
        limbBuffers = buffers(MemoryLayout<Limb>.stride * (ClubLights.fixtures.count + 2))
        boneBuffers = buffers(MemoryLayout<SIMD4<Float>>.stride * 3 * ClubBodies.bones * people)
        whoBuffers = buffers(4 * 2 * people)
        lineBuffers = buffers(MemoryLayout<ClubLine>.stride * Self.mostLines)
        sheetBuffers = buffers(MemoryLayout<ClubSheetPoint>.stride * ClubLights.sheetPoints * ClubLights.mostSheets)
        puffBuffers = buffers(MemoryLayout<SIMD4<Float>>.stride * ClubLights.mostPuffs)
        bandBuffers = buffers(MemoryLayout<Float>.stride * MusicFrame.bandCount)
        guard let solid = depthState(writes: true), let light = depthState(writes: false),
              let mesh = device.makeBuffer(bytes: indices, length: indices.count * 2, options: .storageModeShared),
              limbBuffers.count == Self.slots, boneBuffers.count == Self.slots, whoBuffers.count == Self.slots, lineBuffers.count == Self.slots, sheetBuffers.count == Self.slots, puffBuffers.count == Self.slots, bandBuffers.count == Self.slots else { return nil }
        self.solid = solid
        self.light = light
        self.mesh = mesh

        var dice = Dice(77)
        let clothes: [SIMD3<Float>] = [SIMD3(0.05, 0.05, 0.06), SIMD3(0.7, 0.7, 0.72), SIMD3(0.35, 0.05, 0.08), SIMD3(0.06, 0.1, 0.3),
                                       SIMD3(0.45, 0.42, 0.38), SIMD3(0.12, 0.12, 0.13), SIMD3(0.5, 0.12, 0.35), SIMD3(0.1, 0.3, 0.3)]
        let hairs: [SIMD3<Float>] = [SIMD3(0.03, 0.02, 0.02), SIMD3(0.09, 0.05, 0.03), SIMD3(0.2, 0.12, 0.06), SIMD3(0.45, 0.35, 0.2), SIMD3(0.25, 0.07, 0.03)]
        var colors: [SIMD4<Float>] = []
        for i in 0..<people {
            colors.append(SIMD4(simd_mix(SIMD3<Float>(0.16, 0.08, 0.05), SIMD3<Float>(0.75, 0.52, 0.42), SIMD3(repeating: dice.next())), 0.5))
            let podium = i - ClubCrowd.most          // the first extras: they dress to be seen
            let dyed = clothes[Int(dice.next() * 7.99)]
            colors.append((0..<4).contains(podium) ? (podium == 1 || podium == 2 ? SIMD4(1.1, 0.15, 0.6, 0.8) : SIMD4(1, 1, 1.05, 0.8)) : SIMD4(dyed, 0.2))
            colors.append(SIMD4([SIMD3(0.06, 0.08, 0.16), SIMD3(0.12, 0.16, 0.26), SIMD3(0.04, 0.04, 0.05), SIMD3(0.3, 0.28, 0.25)][Int(dice.next() * 3.99)], 0.1))
            colors.append(SIMD4(dice.chance(0.4) ? SIMD3(0.6, 0.6, 0.62) : SIMD3(0.05, 0.05, 0.06), 0.5))
            colors.append(SIMD4(hairs[Int(dice.next() * 4.99)], 0.7))
        }
        guard let looks = device.makeBuffer(bytes: colors, length: colors.count * 16, options: .storageModeShared) else { return nil }
        self.looks = looks
    }

    func draw(into target: MTLTexture, music: MusicFrame, controls: EffectControls, screen: MTLTexture?,
              commands: MTLCommandBuffer) {
        crowd.update(music, crowd: controls["crowd"], stage: controls.stage, held: controls.held, eye: lastEye, cuts: director.cuts, wall: controls.shot == .wall,
                     reduceMotion: controls.reduceMotion)
        lights.update(music, lasers: controls["lasers"], side: controls["sideLasers"], mirrors: controls["mirrors"], co2: controls["co2"], held: controls.held,
                      stage: crowd.stageUp, haunted: crowd.haunted, reduceMotion: controls.reduceMotion)
        let view = director.update(music, held: controls.shot, pace: controls["cuts"], dancers: crowd.stageUp > 0.6, sitting: crowd.anyoneSitting, zoom: controls["beatZoom"],
                                   reduceMotion: controls.reduceMotion)
        lastEye = view.eye
        makeTargets(target)
        guard let color, let depth else { return }

        free.wait()
        commands.addCompletedHandler { [free] _ in free.signal() }
        slot = (slot + 1) % Self.slots

        let groups = fillPeople(slot, view: view, aspect: Float(target.width) / Float(max(1, target.height)), sharp: view.angle * 1.05, music: music)
        let limbs = fillFixtures(limbBuffers[slot], after: 0, eye: view.eye)
        let lines = min(Self.mostLines, lights.lines.count)
        lights.lines.withUnsafeBytes { lineBuffers[slot].contents().copyMemory(from: $0.baseAddress!, byteCount: lines * MemoryLayout<ClubLine>.stride) }
        let puffs = min(ClubLights.mostPuffs, lights.puffs.count)
        if puffs > 0 {
            lights.puffs.withUnsafeBytes { puffBuffers[slot].contents().copyMemory(from: $0.baseAddress!, byteCount: puffs * 16) }
        }
        let fans = min(ClubLights.mostSheets, lights.sheets.count / ClubLights.sheetPoints)
        if fans > 0 {
            lights.sheets.withUnsafeBytes {
                sheetBuffers[slot].contents().copyMemory(from: $0.baseAddress!, byteCount: fans * ClubLights.sheetPoints * MemoryLayout<ClubSheetPoint>.stride)
            }
        }
        music.bands.withUnsafeBytes { bandBuffers[slot].contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }

        var scene = Scene()
        scene.aspect = Float(target.width) / Float(max(1, target.height))
        scene.matrix = view.matrix(aspect: scene.aspect)
        scene.eye = SIMD4(view.eye, 1)
        scene.haze = SIMD4(lights.hazeColor, simd_mix(0.25 + 1.5 * controls["haze"], 2.6, lights.extraHaze))
        let red = SIMD3<Float>(repeating: lights.dread)
        scene.colorA = SIMD4(simd_mix(lights.colorA, SIMD3(1, 0.02, 0.01), red), 1)
        scene.colorB = SIMD4(simd_mix(lights.colorB, SIMD3(0.8, 0, 0.02), red), 1)
        scene.time = Float(music.time.truncatingRemainder(dividingBy: 1000))
        scene.beat = Float(music.beat.truncatingRemainder(dividingBy: 1024))
        scene.energy = music.energy
        scene.flash = music.flash
        scene.section = [.calm: 0, .groove: 1, .buildUp: 2, .drop: 3, .breakdown: 4][music.section] ?? 1
        scene.presence = music.presence
        scene.wall = lights.dread > 0.4 ? 5 : Float(lights.wallLook.rawValue)       // (5: the eye)
        let up = crowd.stageUp * crowd.stageUp * (3 - 2 * crowd.stageUp)
        scene.more.x = ClubRoom.podiumDown + (ClubRoom.podiumUp - ClubRoom.podiumDown) * up
        var spots = lights.spots

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].resolveTexture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setVertexBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0)
        encoder.setFragmentBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0)
        encoder.setVertexBytes(&spots, length: MemoryLayout<ClubSpot>.stride * spots.count, index: 1)
        encoder.setFragmentBytes(&spots, length: MemoryLayout<ClubSpot>.stride * spots.count, index: 1)
        encoder.setFragmentBuffer(bandBuffers[slot], offset: 0, index: 2)

        encoder.setDepthStencilState(solid)
        encoder.setRenderPipelineState(limb)
        encoder.setVertexBuffer(limbBuffers[slot], offset: 0, index: 2)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: meshCount, indexType: .uint16, indexBuffer: mesh,
                                      indexBufferOffset: 0, instanceCount: limbs)
        encoder.setVertexBuffer(bodies.vertices, offset: 0, index: 2)
        encoder.setVertexBuffer(boneBuffers[slot], offset: 0, index: 3)
        encoder.setVertexBuffer(whoBuffers[slot], offset: 0, index: 4)
        encoder.setVertexBuffer(looks, offset: 0, index: 5)
        for kind in [false, true] {
            encoder.setRenderPipelineState(kind ? hair : person)
            encoder.setFragmentTexture(bodies.see, index: 0)
            for g in groups where g.hair == kind {
                var layer = UInt32(g.see)
                encoder.setFragmentBytes(&layer, length: 4, index: 6)
                encoder.drawIndexedPrimitives(type: .triangle, indexCount: g.mesh.count, indexType: .uint16, indexBuffer: bodies.indices,
                                              indexBufferOffset: g.mesh.firstIndex * 2, instanceCount: g.count, baseVertex: g.mesh.vertex,
                                              baseInstance: g.first)
            }
        }
        encoder.setRenderPipelineState(room)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 36, instanceCount: ClubShaders.boxCount)
        var discs = lights.mirrors
        if !discs.isEmpty {
            encoder.setRenderPipelineState(mirrors)
            encoder.setVertexBytes(&discs, length: MemoryLayout<ClubMirror>.stride * discs.count, index: 2)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: discs.count)
        }

        encoder.setDepthStencilState(light)
        if puffs > 0 {
            encoder.setRenderPipelineState(fog)
            encoder.setVertexBuffer(puffBuffers[slot], offset: 0, index: 2)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: puffs)
        }
        if fans > 0 {
            encoder.setRenderPipelineState(sheets)
            encoder.setVertexBuffer(sheetBuffers[slot], offset: 0, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3, instanceCount: fans * (ClubLights.sheetPoints - 1))
        }
        encoder.setRenderPipelineState(glows)
        encoder.setVertexBuffer(lineBuffers[slot], offset: 0, index: 2)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: lines)
        encoder.setRenderPipelineState(beams)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: ClubLights.heads)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: ClubLights.spotCount - ClubLights.backlight,
                               baseInstance: ClubLights.backlight)
        encoder.endEncoding()
    }

    private func makeTargets(_ target: MTLTexture) {
        guard color?.width != target.width || color?.height != target.height else { return }
        func texture(_ format: MTLPixelFormat) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: target.width, height: target.height, mipmapped: false)
            d.textureType = .type2DMultisample
            d.sampleCount = 4
            d.usage = .renderTarget
            d.storageMode = .memoryless
            return device.makeTexture(descriptor: d)
        }
        color = texture(EffectStage.format)
        depth = texture(.depth32Float)
    }

    /// The moving heads themselves: a dark body that turns with the beam, and a lens that glares when it points at you.
    private func fillFixtures(_ buffer: MTLBuffer, after first: Int, eye: SIMD3<Float>) -> Int {
        let out = buffer.contents().bindMemory(to: Limb.self, capacity: ClubLights.fixtures.count + 2)
        for (n, i) in ClubLights.fixtures.enumerated() {
            let spot = lights.spots[i]
            let p = SIMD3(spot.position.x, spot.position.y, spot.position.z), d = SIMD3(spot.direction.x, spot.direction.y, spot.direction.z)
            out[first + n] = Limb(a: SIMD4(p - d * 0.34, 0.11), b: SIMD4(p - d * 0.10, 0.15), side: SIMD4(0, 0, 1, 1), color: SIMD4(0.05, 0.05, 0.06, 0.8))
            let toward = max(0, simd_dot(d, simd_normalize(eye - p)))
            let glare = spot.position.w * (0.35 + 2.2 * pow(toward, 12))
            let up = SIMD3<Float>(0, 0.02, 0), lens = p + d * 0.08
            lights.add(ClubLine(a: SIMD4(lens - up, 0.075), b: SIMD4(lens + up, 0.075), color: SIMD4(SIMD3(spot.color.x, spot.color.y, spot.color.z) * glare, 0)))
        }
        // The side lasers' boxes, on the balcony rails.
        for (n, side) in [Float(-1), 1].enumerated() {
            let p = ClubLights.crossfire * SIMD3(side, 1, 1)
            out[first + ClubLights.fixtures.count + n] = Limb(a: SIMD4(p + SIMD3(side * 0.36, 0, 0), 0.13), b: SIMD4(p + SIMD3(side * 0.10, 0, 0), 0.13),
                                                              side: SIMD4(0, 0, 1, 1.3), color: SIMD4(0.05, 0.05, 0.06, 0.8))
        }
        return first + ClubLights.fixtures.count + 2
    }

    /// Bends everyone in view, and sorts them by what they wear and how far away they are. Each group is one draw.
    private func fillPeople(_ slot: Int, view: ClubShot.View, aspect: Float, sharp: Float, music: MusicFrame) -> [Group] {
        let boneRows = boneBuffers[slot].contents().bindMemory(to: SIMD4<Float>.self, capacity: ClubCrowd.all * ClubBodies.bones * 3)
        let who = whoBuffers[slot].contents().bindMemory(to: UInt32.self, capacity: ClubCrowd.all * 2)
        let ahead = simd_normalize(view.target - view.eye)
        let wide = atan(tan(view.angle / 2) * max(1, aspect) * 1.15)
        for i in bins.indices { bins[i].removeAll(keepingCapacity: true) }
        for i in crowd.present {
            let p = crowd.people[i], s = p.skeleton
            // Nobody blocks the lens, and nobody behind it needs drawing.
            if simd_distance(SIMD2(s.hips.x, s.hips.z), SIMD2(view.eye.x, view.eye.z)) < 1.7, abs(s.head.y - view.eye.y) < 1.2 { continue }
            let to = s.hips - view.eye, far = simd_length(to)
            if far > 3, acos(min(1, simd_dot(to, ahead) / far)) > wide + 1.3 / far { continue }
            bodies.pose(p, into: boneRows + i * ClubBodies.bones * 3)
            let level = far * sharp < 5.5 ? 0 : far * sharp < 12 ? 1 : 2
            bins[bodies.outfit(p) * ClubBodies.levels + level].append(UInt32(i))
            bins[bodies.hair(p) * ClubBodies.levels + level].append(UInt32(i))
            if case .guest(let kind) = p.role, kind != .waiting {
                // A drink: in the hand, or in front of whoever has had enough.
                let at = kind == .asleep ? SIMD3(ClubRoom.barX + 0.1, ClubRoom.barTop, p.home.z + 0.38) : s.handR + SIMD3(0, 0.0, 0) + s.front * 0.05
                lights.add(ClubLine(a: SIMD4(at, 0.022), b: SIMD4(at + SIMD3(0, 0.11, 0), 0.026), color: SIMD4(0.5, 0.26, 0.07, 0)))
            }
            if p.haunt > 0.02 {
                // Their eyes burn.
                let right = simd_normalize(simd_cross(s.up, s.face)), h = p.height
                for e in [Float(-1), 1] {
                    let at = s.head + (s.face * 0.062 + right * e * 0.0185) * h, tick = right * 0.004 * h
                    lights.add(ClubLine(a: SIMD4(at - tick, 0.0055), b: SIMD4(at + tick, 0.0055), color: SIMD4(SIMD3(3.2, 0.35, 0.10) * p.haunt, 0)))
                }
            }
            if p.glowStick, p.drive > 0.35 {
                let wave: Float = 0.6 * sin(Float(music.beat) * Float.pi)
                let hand = s.handR + simd_normalize(s.handR - s.elbowR) * 0.05 * p.height
                let d: SIMD3<Float> = simd_normalize(s.handR - s.elbowR + s.chestRight * wave) * 0.13
                let c = p.quirk.y > 0.5 ? SIMD3<Float>(0.3, 1, 0.2) : SIMD3<Float>(1, 0.2, 0.8)
                lights.add(ClubLine(a: SIMD4(hand - d * 0.3, 0.013), b: SIMD4(hand + d * 1.6, 0.013), color: SIMD4(c * 1.8, 0)))
            }
        }
        var groups: [Group] = [], n = 0
        for (i, bin) in bins.enumerated() where !bin.isEmpty {
            for x in bin { who[n] = x; n += 1 }
            let item = bodies.items[i / ClubBodies.levels]
            groups.append(Group(mesh: item.meshes[i % ClubBodies.levels], first: n - bin.count, count: bin.count, hair: item.name.hasPrefix("hair"), see: item.see))
        }
        return groups
    }

    private struct Group { let mesh: ClubBodies.Mesh, first: Int, count: Int, hair: Bool, see: Int }
}
