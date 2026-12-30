// Part of Barbeat, by Ichiro Ashihara (@IchiroA). MIT License.

/// The Club's shaders. The look of the place lives here and in `ClubEffect.fillLimbs`.
enum ClubShaders {
    /// How many boxes the room is made of (see `boxes` below).
    static let boxCount = 28

    static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Scene {
        float4x4 matrix; float4 eye; float4 haze; float4 colorA; float4 colorB;
        float time, beat, energy, flash, section, presence, aspect, wall; float4 more;
    };
    struct Spot { float4 position; float4 direction; float4 color; };
    struct Limb { float4 a, b, side, color; };
    struct Line { float4 a, b, color; };
    constant int spotCount = \(ClubLights.litCount);
    constant int backlight = \(ClubLights.backlight);
    constant int ceilingHeads = \(ClubLights.ceiling);
    constant int sheetPoints = \(ClubLights.sheetPoints);
    constant int co2Jets = \(ClubLights.jets);

    static float hash(float3 p) { p = fract(p * 0.3183099 + 0.1); p *= 17; return fract(p.x * p.y * p.z * (p.x + p.y + p.z)); }
    static float noise(float3 x) {
        float3 i = floor(x), f = fract(x); f = f * f * (3 - 2 * f);
        return mix(mix(mix(hash(i), hash(i + float3(1,0,0)), f.x), mix(hash(i + float3(0,1,0)), hash(i + float3(1,1,0)), f.x), f.y),
                   mix(mix(hash(i + float3(0,0,1)), hash(i + float3(1,0,1)), f.x), mix(hash(i + float3(0,1,1)), hash(i + float3(1,1,1)), f.x), f.y), f.z);
    }

    // The LED wall behind the DJ, at (x, y): the spectrum or a moving shape (`WallLook`), with rings running out on the beat.
    static float3 wall(float2 p, constant Scene &s, constant float *bands, float soft) {
        float2 q = float2((p.x + 6.5) / 13, (p.y - 1.9) / 4.6);
        if (q.x < 0 || q.x > 1 || q.y < 0 || q.y > 1) return 0;
        float mirror = abs(q.x * 2 - 1);
        int band = clamp(int(mirror * 31.99), 0, 31);
        float2 cell = fract(float2(q.x * 64, q.y * 24));
        float led = mix(smoothstep(0.02, 0.14, cell.x) * smoothstep(0.98, 0.86, cell.x) * smoothstep(0.02, 0.14, cell.y) * smoothstep(0.98, 0.86, cell.y), 0.72, soft);
        float row = (floor(q.y * 24) + 0.5) / 24;
        float bar = smoothstep(0.03, -0.01, abs(row - 0.5) * 2 - bands[band] * (0.35 + 0.65 * s.energy));
        float2 at = float2(((floor(q.x * 64) + 0.5) / 64 - 0.5) * 2.8, row - 0.5);
        float d = length(at), turn = 2 * M_PI_F, low = (bands[0] + bands[1] + bands[2]) / 3;
        int kind = int(s.wall + 0.5);
        if (kind == 1) {          // a swirl from the middle, as wide as the bass is loud (straight rays would look like a flag)
            float ray = smoothstep(0.35, 0.65, 0.5 + 0.5 * cos(atan2(at.y, at.x) * 7 + d * 7 - s.beat * turn / 8));
            bar = ray * smoothstep(0.10, 0.22, d) * smoothstep(0.0, 0.25, 0.35 + 1.5 * low - d) * 0.85;
        } else if (kind == 2) {   // a tunnel of frames coming at you
            float m = max(abs(at.x) / 2.8, abs(at.y));
            bar = smoothstep(0.55, 0.8, 0.5 + 0.5 * cos(turn * (log(m + 0.05) * 1.5 - s.beat / 4))) * smoothstep(0.01, 0.1, m) * (0.45 + 0.4 * low);
        } else if (kind == 3) {   // arrows running out to both sides
            bar = smoothstep(0.55, 0.75, 0.5 + 0.5 * cos(turn * ((abs(at.x) + abs(at.y)) * 1.8 - s.beat / 4))) * (0.4 + 0.45 * low);
        } else if (kind == 4) {   // ribbons that sway with the melody
            bar = 0;
            for (int i = 0; i < 3; i++) {
                float y = (0.10 + 0.24 * bands[10 + i * 5]) * sin(at.x * (2.2 + i * 0.7) + s.beat * turn / 16 * (i == 1 ? -1 : 1) + i * 2.1);
                bar += exp(-pow((at.y - y) * 16, 2.0)) * 0.6;
            }
        } else if (kind == 5) {   // something is watching: a slit-eyed stare that wanders, and blinks
            float open = 1 - 0.95 * exp(-pow((fract(s.time / 4.3) - 0.5) * 60, 2.0));
            float lid = (0.40 - 0.24 * at.x * at.x) * open;
            float2 look = float2(0.34 * sin(s.time * 0.7) * smoothstep(-0.3, 0.3, sin(s.time * 0.31)), 0.03 * sin(s.time * 1.1));
            float r = length(at - look), slit = abs(at.x - look.x) + abs(at.y - look.y) * 0.16;
            float iris = smoothstep(0.33, 0.30, r) * (0.45 + 0.55 * (0.5 + 0.5 * cos(atan2(at.y - look.y, at.x - look.x) * 23)));
            bar = max(iris * smoothstep(0.045, 0.075, slit), 0.16 * smoothstep(0.30, 0.34, r)) * smoothstep(0.02, -0.02, abs(at.y) - lid);
            bar = max(bar, smoothstep(0.035, 0.0, abs(abs(at.y) - lid)) * step(0, lid)) * 1.4;
        }
        float ring = kind == 5 ? 0 : exp(-pow((d - fract(s.beat / 2) * 1.9) * 7, 2.0)) * (1 - fract(s.beat / 2)) * s.energy;
        float3 c = mix(s.colorA.rgb, s.colorB.rgb, saturate(mirror * 0.8 + row * 0.3));
        return (c * bar * (0.35 + 0.55 * s.energy) + s.colorB.rgb * ring * 0.8 + c * 0.03) * led * (0.1 + 0.9 * s.presence);
    }

    // Light on a surface: what the spots add at p with normal n (seen along -v).
    static float3 lit(float3 p, float3 n, float3 v, constant Spot *spots, thread float3 &rim) {
        float3 sum = 0; rim = 0;
        float edge = pow(1 - saturate(dot(n, v)), 2.2);
        for (int i = 0; i < spotCount; i++) {
            float3 to = p - spots[i].position.xyz; float d = length(to); to /= d;
            float along = dot(to, spots[i].direction.xyz), cone = spots[i].direction.w;
            float inside = smoothstep(cone - (1 - cone) * 0.7, mix(cone, 1.0, 0.45), along);
            if (inside <= 0) continue;
            float3 c = spots[i].color.rgb * spots[i].position.w * inside / (1 + d * d * 0.012);
            float facing = dot(n, -to);
            sum += c * saturate(facing);
            // Light from behind catches the edges.
            rim += c * edge * saturate(facing + 0.55) * (0.35 + 0.65 * saturate(dot(to, v)));
        }
        return sum;
    }
    static float3 fogged(float3 c, float3 p, constant Scene &s) {
        float d = distance(p, s.eye.xyz);
        float f = 1 - exp(-d * 0.026 * s.haze.w);
        return c * (1 - f * 0.7) + s.haze.rgb * f * 0.46;
    }

    // Bodies.
    struct Body { float4 position [[position]]; float3 world; float3 normal; float4 color; };
    vertex Body body_vertex(uint id [[vertex_id]], uint inst [[instance_id]], constant Scene &s [[buffer(0)]], const device Limb *limbs [[buffer(2)]]) {
        Limb l = limbs[inst];
        int ring = id / 13, seg = id % 13;
        bool top = ring >= 4;
        float lat = (top ? float(ring - 4) / 3 : float(ring) / 3 - 1) * M_PI_2_F;
        float a = float(seg) / 12 * 2 * M_PI_F;
        float3 axis = l.b.xyz - l.a.xyz; float len = length(axis);
        axis = len > 1e-5 ? axis / len : float3(0, 1, 0);
        float3 u = l.side.xyz - axis * dot(l.side.xyz, axis);
        u = length_squared(u) > 1e-5 ? normalize(u) : normalize(cross(axis, float3(0.3, 0.5, 0.8)));
        float3 w = cross(axis, u);
        float r = top ? l.b.w : l.a.w;
        bool hem = l.color.w > 1.5 && top;   // a skirt ends in a straight edge
        float3 round = (cos(a) * u * l.side.w + sin(a) * w) * cos(lat) + axis * (hem ? 0 : sin(lat));
        float3 p = (top ? l.b.xyz : l.a.xyz) + round * r;
        Body o;
        o.world = p;
        o.normal = normalize((cos(a) * u / l.side.w + sin(a) * w) * cos(lat) + axis * sin(lat));
        o.color = float4(l.color.rgb, l.color.w > 1.5 ? 0.2 : l.color.w);
        o.position = s.matrix * float4(p, 1);
        return o;
    }
    fragment float4 body_fragment(Body in [[stage_in]], constant Scene &s [[buffer(0)]], constant Spot *spots [[buffer(1)]]) {
        float3 n = normalize(in.normal), v = normalize(s.eye.xyz - in.world), rim;
        float3 light = lit(in.world, n, v, spots, rim);
        // Mostly a silhouette: a little of the clothes, and a bright edge from the lights behind.
        float3 c = in.color.rgb * light * 0.20 + rim * (0.55 + 0.35 * in.color.a) * 1.7;
        c += in.color.rgb * s.haze.rgb * (0.05 + 0.10 * saturate(n.y * 0.5 + 0.5));
        c *= 0.35 + 0.65 * smoothstep(-0.1, 1.2, in.world.y - (in.world.y > 3.2 ? 3.2 : 0));
        return float4(fogged(c, in.world, s), 1);
    }

    // People: a dressed body or a head of hair, bent by its bones.
    struct Skin { packed_short3 p; uchar what; uchar shade; packed_char3 n; uchar alpha; uchar4 bone; uchar4 weight; ushort2 uv; };
    struct Person { float4 position [[position]]; float3 world; float3 normal; float4 color; float2 uv; float alpha; };
    static Person bent(uint id, uint inst, constant Scene &s, const device Skin *skin, const device float4 *bones, const device uint *who, const device float4 *looks) {
        Skin v = skin[id]; uint i = who[inst];
        float4 r0 = 0, r1 = 0, r2 = 0;
        for (int k = 0; k < 4; k++) {
            if (v.weight[k] == 0) continue;
            const device float4 *b = bones + (i * 21 + v.bone[k]) * 3; float w = float(v.weight[k]) / 255;
            r0 += b[0] * w; r1 += b[1] * w; r2 += b[2] * w;
        }
        float4 p = float4(float3(short3(v.p)) / 25000, 1); float3 n = float3(char3(v.n)) / 127;
        Person o;
        o.world = float3(dot(r0, p), dot(r1, p), dot(r2, p));
        o.normal = normalize(float3(dot(r0.xyz, n), dot(r1.xyz, n), dot(r2.xyz, n)) + 1e-6);
        o.color = v.what < 5 ? looks[i * 5 + v.what] : float4(0.5, 0.5, 0.5, 1);
        o.color.rgb *= float(v.shade) / 127;
        o.uv = float2(v.uv) / 65535; o.alpha = float(v.alpha) / 255;
        o.position = s.matrix * float4(o.world, 1);
        return o;
    }
    vertex Person person_vertex(uint id [[vertex_id]], uint inst [[instance_id]], constant Scene &s [[buffer(0)]], const device Skin *skin [[buffer(2)]],
                                const device float4 *bones [[buffer(3)]], const device uint *who [[buffer(4)]], const device float4 *looks [[buffer(5)]]) {
        return bent(id, inst, s, skin, bones, who, looks);
    }
    vertex Person hair_vertex(uint id [[vertex_id]], uint inst [[instance_id]], constant Scene &s [[buffer(0)]], const device Skin *skin [[buffer(2)]],
                                const device float4 *bones [[buffer(3)]], const device uint *who [[buffer(4)]], const device float4 *looks [[buffer(5)]]) {
        return bent(id, inst, s, skin, bones, who, looks);
    }
    static float4 personColor(float3 world, float3 n, float4 color, constant Scene &s, constant Spot *spots) {
        float3 v = normalize(s.eye.xyz - world), rim;
        float3 light = lit(world, n, v, spots, rim);
        // Mostly a silhouette: a little of the clothes, and a bright edge from the lights behind.
        float3 c = color.rgb * light * 0.36 + rim * (0.55 + 0.35 * color.a) * 1.5;
        c += color.rgb * s.haze.rgb * (0.10 + 0.16 * saturate(n.y * 0.5 + 0.5));
        c *= 0.35 + 0.65 * smoothstep(-0.1, 1.2, world.y - (world.y > 3.2 ? 3.2 : 0));
        return float4(fogged(c, world, s), 1);
    }
    fragment float4 person_fragment(Person in [[stage_in]], constant Scene &s [[buffer(0)]], constant Spot *spots [[buffer(1)]]) {
        // Looking into a sleeve or a waistband, it's dark in there.
        float3 n = normalize(in.normal); float to = dot(n, normalize(s.eye.xyz - in.world));
        float4 c = personColor(in.world, to < 0 ? -n : n, in.color, s, spots);
        c.rgb *= mix(0.12, 1.0, smoothstep(-0.4, -0.1, to));
        return c;
    }
    fragment float4 hair_fragment(Person in [[stage_in]], constant Scene &s [[buffer(0)]], constant Spot *spots [[buffer(1)]],
                                  constant uint &layer [[buffer(6)]], texture2d_array<float> see [[texture(0)]]) {
        // Strands catch the light one by one.
        constexpr sampler smp(filter::linear, mip_filter::linear, address::repeat);
        float x = in.uv.x * 260, strand = fract(sin(floor(x) * 12.9898) * 43758.5453);
        float fine = saturate(1 - fwidth(x) * 1.2);
        if (see.sample(smp, float2(in.uv.x, 1 - in.uv.y), layer).r < 0.35) discard_fragment();
        float3 n = normalize(in.normal), v = normalize(s.eye.xyz - in.world);
        if (dot(n, v) < 0) n = -n;
        in.color.rgb *= 1 + (strand - 0.5) * 0.7 * fine;
        float4 c = personColor(in.world, n, in.color, s, spots);
        // The band of shine across the top.
        float shine = pow(saturate(1 - abs(dot(normalize(n + (strand - 0.5) * 0.25), normalize(float3(0, 1, 0) + v * 0.6)) - 0.8) * 3), 3);
        c.rgb += (s.haze.rgb * 0.35 + 0.02) * shine * (0.4 + 0.6 * strand);
        return c;
    }

    // The room: boxes (center, half size, what it is).
    struct Box { float3 center, size; int kind; };
    static Box boxAt(int i, float podium) {
        if (i >= 21 && i < 25) {                                                              // podiums
            float x[4] = { \(ClubRoom.podiums.map { "\($0)" }.joined(separator: ", ")) };
            return { float3(x[i - 21], podium - 0.6, \(ClubRoom.podiumZ)), float3(0.45, 0.6, 0.45), 3 };
        }
        float barZ = \((ClubRoom.barZ.lowerBound + ClubRoom.barZ.upperBound) / 2), barLong = \((ClubRoom.barZ.upperBound - ClubRoom.barZ.lowerBound) / 2);
        if (i == 25) return { float3(\(ClubRoom.barX), \(ClubRoom.barTop / 2 - 0.03), barZ), float3(0.20, \(ClubRoom.barTop / 2 - 0.03), barLong - 0.05), 4 };   // the bar
        if (i == 26) return { float3(\(ClubRoom.barX), \(ClubRoom.barTop) - 0.03, barZ), float3(0.27, 0.03, barLong), 4 };
        if (i == 27) return { float3(-9.42, 0.62, barZ), float3(0.13, 0.62, barLong), 4 };        // and the shelf behind it
        if (i == 0) return { float3(0, -0.05, 11), float3(9.6, 0.05, 13), 1 };                // floor
        if (i == 1) return { float3(0, 4, 23.2), float3(9.6, 4.6, 0.1), 2 };                  // back wall, with the LEDs
        if (i == 2) return { float3(0, 4, -2.1), float3(9.6, 4.6, 0.1), 0 };
        if (i == 3) return { float3(-9.65, 4, 11), float3(0.1, 4.6, 13), 0 };
        if (i == 4) return { float3(9.65, 4, 11), float3(0.1, 4.6, 13), 0 };
        if (i == 5) return { float3(0, 8.6, 11), float3(9.6, 0.1, 13), 0 };
        if (i == 6) return { float3(-8.65, 3.15, 9.7), float3(0.95, 0.15, 8.9), 0 };          // balconies
        if (i == 7) return { float3(8.65, 3.15, 9.7), float3(0.95, 0.15, 8.9), 0 };
        if (i == 8) return { float3(0, 0.45, 20.9), float3(4.6, 0.45, 2.2), 3 };              // stage
        if (i == 9) return { float3(0, 1.4, 19.75), float3(1.9, 0.52, 0.32), 3 };             // decks
        if (i < 13) return { float3(0, 6.85, float(i - 10) * 5 + 5.5), float3(7.4, 0.07, 0.07), 0 };  // trusses
        if (i < 15) return { float3(i == 13 ? -5.6 : 5.6, 1.9, 20.6), float3(0.75, 1.9, 0.6), 0 };    // speakers
        float side = i % 2 ? -1 : 1; int k = (i - 15) / 2;                                    // columns
        return { float3(side * 7.75, 4, 3.5 + float(k) * 6), float3(0.13, 4.6, 0.13), 0 };
    }
    struct Room { float4 position [[position]]; float3 world; float3 normal; int kind [[flat]]; };
    vertex Room room_vertex(uint id [[vertex_id]], uint inst [[instance_id]], constant Scene &s [[buffer(0)]]) {
        Box b = boxAt(inst, s.more.x);
        int face = id / 6, axis = face / 2; float sign = face % 2 ? 1 : -1;
        int k = id % 6;
        float2 c = float2((k == 1 || k > 3) ? 1 : -1, (k == 2 || k == 3 || k == 5) ? 1 : -1);
        float3 p, n = 0;
        p[axis] = sign; p[(axis + 1) % 3] = c.x; p[(axis + 2) % 3] = c.y; n[axis] = sign;
        Room o; o.world = b.center + p * b.size; o.normal = n; o.kind = b.kind; o.position = s.matrix * float4(o.world, 1);
        return o;
    }
    fragment float4 room_fragment(Room in [[stage_in]], constant Scene &s [[buffer(0)]], constant Spot *spots [[buffer(1)]], constant float *bands [[buffer(2)]]) {
        float3 n = normalize(in.normal), v = normalize(s.eye.xyz - in.world), rim;
        float3 light = lit(in.world, n, v, spots, rim);
        float3 c = light * 0.05 + s.haze.rgb * 0.05;
        if (in.kind == 1) {
            // A polished dark floor: pools of light, and the wall's reflection.
            c = light * 0.11;
            float3 r = reflect(-v, n);
            if (r.z > 0.02) {
                float t = (23.1 - in.world.z) / r.z; float3 hit = in.world + r * t;
                float smear = noise(float3(in.world.xz * 5, 0)) - 0.5;
                c += wall(hit.xy + float2(smear * 0.5, smear * 1.2), s, bands, 1) * 0.22 * pow(1 - saturate(v.y), 2.0);
            }
        } else if (in.kind == 2 && n.z < -0.5) {
            c += wall(in.world.xy, s, bands, 0) * 1.25;
        } else if (in.kind == 4) {   // dark wood
            c = light * float3(0.16, 0.09, 0.05) * (0.75 + 0.5 * noise(in.world * float3(6, 40, 3)));
        } else if (in.kind == 3) {
            c = light * 0.04 + s.colorB.rgb * 0.015 * s.presence;
        }
        return float4(fogged(c, in.world, s), 1);
    }

    // Beams through the haze: a soft strip along each moving head's light, facing the camera.
    struct Beam { float4 position [[position]]; float3 world; float3 uv; float3 color; float tight; };
    vertex Beam beam_vertex(uint id [[vertex_id]], uint inst [[instance_id]], constant Scene &s [[buffer(0)]], constant Spot *spots [[buffer(1)]]) {
        Spot l = spots[inst];
        float along = id / 2, side = (id % 2) * 2.0 - 1;
        bool tight = int(inst) >= ceilingHeads && int(inst) != backlight;
        float3 p = l.position.xyz + l.direction.xyz * l.color.w * along;
        float width = (tight ? 0.07 : 0.09) + l.color.w * along * tan(acos(l.direction.w)) * (tight ? 0.55 : 1.25);
        float3 across = cross(l.direction.xyz, normalize(p - s.eye.xyz));
        across = length_squared(across) > 1e-4 ? normalize(across) : float3(1, 0, 0);
        Beam o; o.tight = tight ? 1 : 0; o.world = p + across * side * width; o.uv = float3(side * width, along, width); o.color = l.color.rgb * l.position.w;
        o.position = s.matrix * float4(o.world, 1);
        return o;
    }
    fragment float4 beam_fragment(Beam in [[stage_in]], constant Scene &s [[buffer(0)]]) {
        float x = clamp(in.uv.x / in.uv.z, -1.0, 1.0), t = in.uv.y;   // (divided here so a cone stays even on both sides)
        float soft = exp(-x * x * 3.2) * (1 - x * x);
        float smoke = 0.55 + 0.9 * noise(in.world * 0.9 + float3(s.time * 0.12, -s.time * 0.05, s.time * 0.09)) * noise(in.world * 2.3 - float3(s.time * 0.2, 0, 0)) * 2;
        // The columns' tight beams carry across the whole room.
        float fall = mix(0.10 + 0.9 * exp(-t * 3.4), 0.34 + 0.66 * exp(-t * 2.2), in.tight);
        float near = smoothstep(0.4, 2.5, distance(in.world, s.eye.xyz));
        return float4(in.color * soft * smoke * fall * near * s.haze.w * 0.42, 0);
    }

    // Lasers, tubes and glow sticks.
    struct Ray { float4 position [[position]]; float3 world; float side; float along; float4 color; };
    vertex Ray line_vertex(uint id [[vertex_id]], uint inst [[instance_id]], constant Scene &s [[buffer(0)]], const device Line *lines [[buffer(2)]]) {
        Line l = lines[inst];
        float along = id / 2, side = (id % 2) * 2.0 - 1;
        float4 e = along > 0.5 ? l.b : l.a;
        float3 across = cross(l.b.xyz - l.a.xyz, e.xyz - s.eye.xyz);
        across = length_squared(across) > 1e-6 ? normalize(across) : float3(1, 0, 0);
        // At least a pixel or so wide, however far away.
        float width = max(e.w, distance(e.xyz, s.eye.xyz) * 0.0011) * 2.2;
        Ray o; o.world = e.xyz + across * side * width; o.side = side; o.along = along; o.color = l.color;
        o.position = s.matrix * float4(o.world, 1);
        return o;
    }
    fragment float4 line_fragment(Ray in [[stage_in]], constant Scene &s [[buffer(0)]]) {
        float x = in.side, core = exp(-x * x * 18), halo = exp(-x * x * 3.5) * (1 - x * x);
        float k = 1;
        if (in.color.w > 0.5) {   // a laser shows only where there's smoke
            k = (0.35 + 0.65 * s.haze.w) * (0.35 + 1.1 * noise(in.world * 1.6 + float3(s.time * 0.3, 0, s.time * 0.2))) * (1 - 0.6 * in.along);
            k *= smoothstep(0.3, 2, distance(in.world, s.eye.xyz));
        }
        return float4((in.color.rgb * (halo * 0.7 + core) + core * (in.color.w > 0.5 ? 0.04 + 0.9 * exp(-in.along * 14) : 0.35) * length(in.color.rgb)) * k, 0);
    }

    // Bounce mirrors: round, in a dark frame, showing a little of the room.
    struct MirrorDisc { float4 center, normal, color; };
    struct MirrorOut { float4 position [[position]]; float3 world; float3 normal; float2 uv; float3 color; };
    vertex MirrorOut mirror_vertex(uint id [[vertex_id]], uint inst [[instance_id]], constant Scene &s [[buffer(0)]], constant MirrorDisc *mirrors [[buffer(2)]]) {
        MirrorDisc m = mirrors[inst]; float3 n = m.normal.xyz;
        float3 u = normalize(cross(n, abs(n.y) < 0.9 ? float3(0, 1, 0) : float3(1, 0, 0))), w = cross(u, n);
        MirrorOut o; o.uv = float2((id % 2) * 2.0 - 1, (id / 2) * 2.0 - 1); o.normal = n; o.color = m.color.rgb;
        o.world = m.center.xyz + (u * o.uv.x + w * o.uv.y) * m.center.w;
        o.position = s.matrix * float4(o.world, 1);
        return o;
    }
    fragment float4 mirror_fragment(MirrorOut in [[stage_in]], constant Scene &s [[buffer(0)]], constant Spot *spots [[buffer(1)]], constant float *bands [[buffer(2)]]) {
        float r = length(in.uv);
        if (r > 1) discard_fragment();
        float3 v = normalize(in.world - s.eye.xyz), n = normalize(in.normal);
        if (r > 0.86 || dot(n, v) > 0) return float4(fogged(s.haze.rgb * 0.12 + 0.012, in.world, s), 1);
        float3 d = reflect(v, n), c = s.haze.rgb * 0.45 + mix(s.colorB.rgb, s.colorA.rgb, saturate(d.y * 0.5 + 0.5)) * 0.10;
        for (int i = 0; i < spotCount; i++) c += spots[i].color.rgb * spots[i].position.w * pow(saturate(dot(d, normalize(spots[i].position.xyz - in.world))), 90) * 0.5;
        if (d.z > 0.02) c += wall((in.world + d * ((23.1 - in.world.z) / d.z)).xy, s, bands, 1) * 0.6;
        c += in.color * (0.35 + 1.6 * exp(-r * r * 6));
        return float4(fogged(c, in.world, s), 1);
    }

    // Solid sheets of laser light: a fan of triangles from the projector.
    struct SheetPoint { float4 from, to, color; };
    struct Sheet { float4 position [[position]]; float3 world; float3 normal; float3 from; float3 color [[centroid_perspective]]; float2 ray [[centroid_perspective]]; };
    vertex Sheet sheet_vertex(uint id [[vertex_id]], uint inst [[instance_id]], constant Scene &s [[buffer(0)]], const device SheetPoint *points [[buffer(2)]]) {
        int seg = sheetPoints - 1, i = int(inst) / seg * sheetPoints + int(inst) % seg;
        SheetPoint a = points[i], b = points[i + 1], p = id == 2 ? b : a;
        Sheet o; o.from = a.from.xyz; o.world = id == 0 ? a.from.xyz : p.to.xyz;
        o.color = id == 0 ? (a.color.rgb + b.color.rgb) * 0.5 : p.color.rgb;
        // Where across the fan (x / y), kept true along each ray.
        o.ray = id == 0 ? float2(0) : float2(float(int(inst) % seg + (id == 2 ? 1 : 0)) / seg, 1);
        o.normal = normalize(cross(a.to.xyz - a.from.xyz, b.to.xyz - a.from.xyz));
        o.position = s.matrix * float4(o.world, 1);
        return o;
    }
    fragment float4 sheet_fragment(Sheet in [[stage_in]], constant Scene &s [[buffer(0)]]) {
        float3 view = in.world - s.eye.xyz; float away = length(view);
        // Seen along its surface there's more lit smoke in the way, so it's brighter.
        float edge = min(1 / max(0.05, abs(dot(normalize(in.normal), view / away))), 5.0);
        float3 q = in.world + float3(s.time * 0.25, 0, s.time * 0.35);
        float swirl = noise(q * 0.8 + 2 * noise(q * 0.5)) * 0.65 + noise(q * 2.4 - float3(0, 0, s.time * 0.5)) * 0.35;
        float smoke = 0.40 + 1.5 * smoothstep(0.30, 0.72, swirl);
        // Fine streaks along the rays, and a sharp bright border.
        float u = saturate(in.ray.x / max(1e-3, in.ray.y)), k = float(int(in.from.x));
        float streak = 0.55 + 0.9 * noise(float3(u * 70, s.time * 0.5, k)) * (0.5 + noise(float3(u * 260, s.time * 0.8, k)));
        float border = 1 + 3.0 * exp(-min(u, 1 - u) * 160);
        float t = distance(in.world, in.from);
        float fall = 0.35 + 0.65 * exp(-t * 0.12) + 2.0 * exp(-t * 1.2);
        // (Never brighter than a beam, whatever the angle.)
        float much = min(edge * smoke * streak * border * fall * 0.20, 2.2) * smoothstep(0.3, 3.0, away) * (0.35 + 0.65 * s.haze.w);
        return float4(max(in.color, 0) * much, 0);
    }

    // CO2 jets along the front of the stage: puffs that shoot up, billow, then sink (it's cold) and clear.
    struct Puff { float4 position [[position]]; float3 world; float2 uv; float3 color; float alpha; float seed; };
    vertex Puff fog_vertex(uint id [[vertex_id]], uint inst [[instance_id]], constant Scene &s [[buffer(0)]], constant Spot *spots [[buffer(1)]], const device float4 *puffs [[buffer(2)]]) {
        float age = puffs[inst].x, jet = puffs[inst].y, k = puffs[inst].z;
        float3 r = float3(hash(float3(k, 1, 2)), hash(float3(k, 5, 3)), hash(float3(k, 7, 11)));
        Puff o; o.uv = float2((id % 2) * 2.0 - 1, (id / 2) * 2.0 - 1); o.seed = r.x * 40;
        o.position = float4(2, 2, 2, 1); o.world = 0; o.color = 0; o.alpha = 0;
        if (age <= 0 || age > 5) return o;
        float x = (jet - (co2Jets - 1) * 0.5) * 1.9;
        float rise = 1 - exp(-age * 3.0);
        float3 p = float3(x, 0.95, 18.85) + float3(x * 0.05, 2.6 + r.y * 2.6, -0.7) * rise;
        p += (r - 0.5) * float3(1.5 + age * 0.9, 0.9, 1.5 + age * 0.9) * rise * rise;
        p.y -= 0.16 * age * age;
        p.x += 0.25 * sin(age * 1.3 + r.z * 6) * rise;
        float size = 0.12 + 0.85 * rise * (0.7 + 0.6 * r.z) + 0.12 * age;
        float a = 0.62 * smoothstep(0.0, 0.05, age) * exp(-age * 1.05) * (1 - smoothstep(2.6, 5.0, age));
        // Lit like everything else, from any side.
        float3 light = 0.10 + s.haze.rgb * 0.9;
        for (int i = 0; i < spotCount; i++) {
            float3 to = p - spots[i].position.xyz; float d = length(to);
            float cone = spots[i].direction.w;
            light += spots[i].color.rgb * spots[i].position.w * smoothstep(cone - (1 - cone) * 1.5, 1.0, dot(to / d, spots[i].direction.xyz)) / (1 + d * d * 0.012) * 0.16;
        }
        light = light / (1 + 0.55 * light);
        float3 f = normalize(s.eye.xyz - p), across = normalize(cross(float3(0, 1, 0), f)), up = cross(f, across);
        float turn = r.z * 6.28 + age * (r.x - 0.5);
        float2 q = float2(cos(turn) * o.uv.x - sin(turn) * o.uv.y, sin(turn) * o.uv.x + cos(turn) * o.uv.y);
        o.world = p + (across * q.x + up * q.y) * size;
        o.color = light; o.alpha = a * smoothstep(1.0, 4.5, distance(p, s.eye.xyz));
        o.position = s.matrix * float4(o.world, 1);
        return o;
    }
    fragment float4 fog_fragment(Puff in [[stage_in]], constant Scene &s [[buffer(0)]]) {
        float d = length(in.uv);
        if (d >= 1) discard_fragment();
        float n = noise(float3(in.uv * 2.2, in.seed + s.time * 0.8)) * 0.65 + noise(float3(in.uv * 5, in.seed - s.time)) * 0.35;
        float a = in.alpha * smoothstep(1.0, 0.25, d + (n - 0.5) * 0.7);
        return float4(in.color * (0.75 + 0.5 * n) * a, a);
    }
    """
}
