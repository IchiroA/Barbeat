// Part of Barbeat, by Ichiro Ashihara (@IchiroA). MIT License.
import Foundation
import Metal
import simd

/// The people's bodies: clothes, hair and all, each at three levels of detail, bent by a `Skeleton`.
/// Made from MakeHuman's free (CC0) models by scripts/bodies; `Bodies.bin` holds them in units of their own height.
final class ClubBodies {
    static let bones = 21
    static let levels = 3
    /// The names in the file. A `Dancer`'s `outfit` and `hair` count along these.
    private static let women = ["tee_jeans", "tank_jeans", "tee_shorts", "tank_shorts", "shirt_skirt", "crop_leggings"]
    private static let men = ["long_jeans", "shirt_jeans", "tee_jeans_m", "tank_jeans_m", "jacket_jeans", "overalls"]
    private static let womensHair = ["bob01", "bob02", "braid01", "long01", "ponytail01"]
    private static let mensHair = ["afro01", "short01", "short02", "short03", "short04"]
    static var file = Bundle.main.url(forResource: "Bodies", withExtension: "bin")

    struct Mesh { var firstIndex = 0, count = 0, vertex = 0 }
    /// Where the joints are when standing still.
    struct Rest {
        var j: [SIMD3<Float>]
        var hips: SIMD3<Float> { j[0] }
        var waist: SIMD3<Float> { j[1] }
        var neck: SIMD3<Float> { j[2] }
        var head: SIMD3<Float> { j[3] }
    }
    struct Item { var name = "", see = 0, rest = Rest(j: []), meshes: [Mesh] = [] }

    /// How see-through each hairstyle is, a layer each.
    static let seeSize = 512
    let see: MTLTexture
    let vertices: MTLBuffer
    let indices: MTLBuffer
    let items: [Item]
    private let outfits: [[Int]]
    private let hairs: [[Int]]

    init?(device: MTLDevice) {
        guard let file = Self.file, let packed = NSData(contentsOf: file), let raw = try? packed.decompressed(using: .zlib) else { return nil }
        let data = raw as Data
        var at = 0
        func number() -> Int? {
            guard at + 4 <= data.count else { return nil }
            defer { at += 4 }
            return data.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: at, as: UInt32.self))) }
        }
        guard number() == 0x31424242, let count = number(), count < 200, number() == Self.levels else { return nil }   // "BBB1"
        var items: [Item] = [], v = Data(), t = Data(), sees = 0
        let kind = MTLTextureDescriptor()
        kind.textureType = .type2DArray
        kind.pixelFormat = .r8Unorm
        (kind.width, kind.height, kind.arrayLength) = (Self.seeSize, Self.seeSize, Self.womensHair.count + Self.mensHair.count)
        kind.mipmapLevelCount = 4
        kind.usage = .shaderRead
        guard let see = device.makeTexture(descriptor: kind) else { return nil }
        for _ in 0..<count {
            guard at + 32 + 18 * 12 <= data.count else { return nil }
            var item = Item()
            item.name = String(decoding: data[at..<(at + 32)].prefix { $0 != 0 }, as: UTF8.self)
            at += 32
            let f: [Float] = (0..<54).map { _ in Float(bitPattern: UInt32(number() ?? 0)) }
            item.rest = Rest(j: (0..<18).map { SIMD3(f[$0 * 3], f[$0 * 3 + 1], f[$0 * 3 + 2]) })
            if item.name.hasPrefix("hair_") {
                let bytes = Self.seeSize * Self.seeSize
                guard sees < kind.arrayLength, at + bytes <= data.count else { return nil }
                var layer = [UInt8](data[at..<(at + bytes)]), size = Self.seeSize
                at += bytes
                for level in 0..<kind.mipmapLevelCount {
                    see.replace(region: MTLRegionMake2D(0, 0, size, size), mipmapLevel: level, slice: sees, withBytes: layer, bytesPerRow: size, bytesPerImage: 0)
                    let half = size / 2, from = layer
                    layer = (0..<(half * half)).map { i in
                        let x = i % half * 2, y = i / half * 2 * size
                        return UInt8((Int(from[y + x]) + Int(from[y + x + 1]) + Int(from[y + size + x]) + Int(from[y + size + x + 1])) / 4)
                    }
                    size = half
                }
                item.see = sees
                sees += 1
            }
            for _ in 0..<Self.levels {
                guard let nv = number(), let nt = number(), at + nv * 24 + nt * 2 <= data.count else { return nil }
                item.meshes.append(Mesh(firstIndex: t.count / 2, count: nt, vertex: v.count / 24))
                v.append(data[at..<(at + nv * 24)]); at += nv * 24
                t.append(data[at..<(at + nt * 2)]); at += nt * 2
            }
            items.append(item)
        }
        func find(_ kind: String, _ names: [String]) -> [Int] { names.compactMap { n in items.firstIndex { $0.name == kind + n } } }
        outfits = [find("outfit_", Self.men), find("outfit_", Self.women)]
        hairs = [find("hair_", Self.mensHair), find("hair_", Self.womensHair)]
        guard outfits.allSatisfy({ $0.count == 6 }), hairs.allSatisfy({ $0.count == 5 }),
              let vertices = v.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: v.count, options: .storageModeShared) }),
              let indices = t.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: t.count, options: .storageModeShared) }) else { return nil }
        self.items = items
        self.see = see
        self.vertices = vertices
        self.indices = indices
    }

    func outfit(_ p: Dancer) -> Int { outfits[p.woman ? 1 : 0][p.outfit % 6] }
    func hair(_ p: Dancer) -> Int { hairs[p.woman ? 1 : 0][p.hair % 5] }

    // MARK: Bending

    private typealias V = SIMD3<Float>
    /// A turn whose y runs along `axis`, with x as near `side` as it can be.
    private static func frame(_ axis: V, _ side: V) -> simd_float3x3 {
        let y = simd_normalize(axis)
        var x = side - y * simd_dot(side, y)
        x = simd_length_squared(x) > 1e-7 ? simd_normalize(x) : simd_normalize(simd_cross(y, abs(y.x) < 0.8 ? V(1, 0, 0) : V(0, 0, 1)))
        return simd_float3x3(x, y, simd_cross(x, y))
    }

    /// Writes one person's bones: each takes a point of the standing body to where it is in the room, as three rows.
    func pose(_ p: Dancer, into out: UnsafeMutablePointer<SIMD4<Float>>) {
        let s = p.skeleton, h = p.height, r = items[outfit(p)].rest.j, wide = h * p.broad
        func put(_ i: Int, _ m: simd_float3x3, _ from: V, _ to: V) {
            let t = to - m * from
            out[i * 3] = SIMD4(m.columns.0.x, m.columns.1.x, m.columns.2.x, t.x)
            out[i * 3 + 1] = SIMD4(m.columns.0.y, m.columns.1.y, m.columns.2.y, t.y)
            out[i * 3 + 2] = SIMD4(m.columns.0.z, m.columns.1.z, m.columns.2.z, t.z)
        }
        /// The bone from a0 to b0 goes from a to b, stretching to fit; what was toward side0 is now toward side.
        @discardableResult func bone(_ i: Int, _ a0: V, _ b0: V, _ side0: V, _ a: V, _ b: V, _ side: V, _ width: Float) -> simd_float3x3 {
            let old = Self.frame(b0 - a0, side0), new = Self.frame(b - a, side)
            let long = simd_length(b - a) / max(1e-5, simd_length(b0 - a0))
            put(i, new * simd_float3x3(diagonal: V(width, long, width)) * old.transpose, a0, a)
            return new * old.transpose
        }
        let x = V(1, 0, 0), z = V(0, 0, 1), up = V(0, 1, 0)
        let pelvis = bone(0, r[0], r[1], x, s.hips, s.waist, s.hipRight, wide)
        bone(1, r[0], r[1], x, s.hips, s.waist, s.hipRight + s.chestRight, wide)
        let chest = bone(2, r[1], r[2], x, s.waist, s.neck, s.chestRight, wide)

        // The head looks where they look, its top as near as it goes to the line of the neck.
        let tall = simd_normalize(s.head - s.neck + s.up * 0.03 * h)
        let right = simd_normalize(simd_cross(tall, s.face)), top = simd_cross(s.face, right)
        let turn = simd_float3x3(right, top, s.face)
        let skull0 = r[3] - V(0, 0.05, 0.012), skull = s.head - turn * V(0, 0.05, 0.012) * h
        bone(3, r[2], skull0, x, s.neck, skull, right + s.chestRight, h)
        put(4, turn * h, r[3], s.head)

        for side in 0..<2 {
            let l = side == 0
            // Arms: the shoulder end turns with the chest, the elbow end with the elbow.
            let sh0 = r[4 + side], el0 = r[6 + side], ha0 = r[8 + side]
            let sh = l ? s.shoulderL : s.shoulderR, el = l ? s.elbowL : s.elbowR, ha = l ? s.handL : s.handR
            let out0 = (el0 - sh0) - (ha0 - sh0) * (simd_dot(el0 - sh0, ha0 - sh0) / simd_length_squared(ha0 - sh0))
            let bend = l ? s.elbowOutL : s.elbowOutR
            func swung(_ body: simd_float3x3, _ a0: V, _ b0: V, _ a: V, _ b: V) -> V {
                simd_quatf(from: body * simd_normalize(b0 - a0), to: simd_normalize(b - a)).act(body * z)
            }
            bone(5 + side, sh0, el0, z, sh, el, swung(chest, sh0, el0, sh, el), wide)
            bone(7 + side, sh0, el0, out0, sh, el, bend, wide)
            bone(9 + side, el0, ha0, out0, el, ha, bend, h)
            let on0 = simd_normalize(ha0 - el0), on = simd_normalize(ha - el)
            bone(11 + side, ha0, ha0 + on0, out0, ha, ha + on * h, bend, h)
            // Legs the same, from the hips.
            let hi0 = r[10 + side], kn0 = r[12 + side], an0 = r[14 + side]
            let hi = l ? s.hipL : s.hipR, kn = l ? s.kneeL : s.kneeR, an = l ? s.footL : s.footR
            let knee = l ? s.kneeOutL : s.kneeOutR, toes = l ? s.toeL : s.toeR
            bone(13 + side, hi0, kn0, z, hi, kn, swung(pelvis, hi0, kn0, hi, kn), wide)
            bone(15 + side, hi0, kn0, z, hi, kn, knee, wide)
            bone(17 + side, kn0, an0, z, kn, an, knee, wide)
            bone(19 + side, an0, an0 + z, up, an, an + toes * h, s.up + simd_normalize(kn - an) * 0.25, h)
        }
    }
}
