//
//  BuddyMedalShine.swift
//  boringNotch
//
//  kxisland: the light that runs over the metal and the enamel of a large medal
//  as it tilts. The badge was rendered in a room of five lamps (ML_ROOM in
//  medals.py). For every pixel this works out what it mirrors now and what it
//  mirrored in the picture, and draws the difference: nothing at rest, and
//  highlights that move on from where they are. The shader is compiled when it
//  is first needed: building the app must not need Xcode's Metal toolchain.
//

import AppKit
import Metal
import QuartzCore

@MainActor
final class BuddyMedalShine {
    let layer = CAMetalLayer()

    private struct Machine: @unchecked Sendable {
        let device: MTLDevice, queue: MTLCommandQueue, pipeline: MTLRenderPipelineState
    }
    private static var machine: Machine?
    private static let making = Task.detached(priority: .utility) { make() }

    /// Compiling takes half a second the first time, so the collection asks for it before a medal is opened.
    static func prepare() async {
        if machine == nil { machine = await making.value }
    }

    private nonisolated static func make() -> Machine? {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: source, options: nil) else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "corner")
        descriptor.fragmentFunction = library.makeFunction(name: "shine")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        return Machine(device: device, queue: queue, pipeline: pipeline)
    }

    private let machine: Machine
    private let badge: MTLTexture, normals: MTLTexture
    private var drawn = SIMD2<Float>(.infinity, 0)

    init?(badge: CGImage?, normals: CGImage?) {
        guard let badge, let normals, let machine = Self.machine,
              let badgeTexture = Self.texture(badge, bits: 8, on: machine.device),
              let normalTexture = Self.texture(normals, bits: 16, on: machine.device) else { return nil }
        self.machine = machine
        self.badge = badgeTexture
        self.normals = normalTexture
        layer.device = machine.device
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.isOpaque = false
        layer.presentsWithTransaction = true
        layer.drawableSize = CGSize(width: badge.width, height: badge.height)
    }

    /// How far the badge is turned, in radians: to the right, and downwards.
    func draw(x: CGFloat, y: CGFloat) {
        var turn = SIMD2(Float(x), Float(y))
        guard turn != drawn, let drawable = layer.nextDrawable(),
              let commands = machine.queue.makeCommandBuffer() else { return }
        drawn = turn
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor()
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(machine.pipeline)
        encoder.setFragmentTexture(badge, index: 0)
        encoder.setFragmentTexture(normals, index: 1)
        encoder.setFragmentBytes(&turn, length: MemoryLayout<SIMD2<Float>>.size, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        commands.commit()
        // With the layers' transaction, so that the light stays on the badge.
        commands.waitUntilScheduled()
        drawable.present()
    }

    /// The numbers as they are in the file. The slopes need 16 bits: with 8 a lamp's edge is a staircase.
    private static func texture(_ image: CGImage, bits: Int, on device: MTLDevice) -> MTLTexture? {
        let width = image.width, height = image.height
        guard let space = image.colorSpace, space.model == .rgb,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: bits, bytesPerRow: width * bits / 2, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | (bits == 16 ? CGBitmapInfo.byteOrder16Little.rawValue : 0)),
              let bytes = context.data else { return nil }
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: bits == 16 ? .rgba16Unorm : .rgba8Unorm, width: width, height: height, mipmapped: false)
        let texture = device.makeTexture(descriptor: descriptor)
        texture?.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: width * bits / 2)
        return texture
    }

    private nonisolated static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Corner { float4 position [[position]]; float2 place; };

    vertex Corner corner(uint id [[vertex_id]]) {
        float2 p = float2(id == 1 ? 2 : 0, id == 2 ? 2 : 0);
        return { float4(p.x * 2 - 1, 1 - p.y * 2, 0, 1), p };
    }

    // A lamp: its middle and half its size, how far it is turned, its brightness and colour.
    struct Lamp { float2 middle, half_; float turn, power; float3 colour; };
    constant Lamp lamps[5] = {
        { {-0.40,  0.44}, {0.27, 0.19},  0.663, 7.5, {1.00, 0.99, 0.96} },
        { { 0.92,  0.16}, {0.10, 0.62}, -0.140, 4.2, {0.96, 0.98, 1.00} },
        { { 0.22, -0.78}, {0.55, 0.09},  0.175, 2.4, {1.00, 0.93, 0.84} },
        { {-1.25, -0.35}, {0.16, 0.75},  0.244, 2.2, {0.97, 0.98, 1.00} },
        { { 0.00,  1.75}, {1.50, 0.30},  0.000, 2.6, {1.00, 1.00, 1.00} },
    };

    float inside(float2 p, float2 size, float soft) {
        float2 d = smoothstep(-size - soft, -size + soft, p) * smoothstep(-size - soft, -size + soft, -p);
        return d.x * d.y;
    }
    float2 turned(float2 p, float a) { return float2(p.x * cos(a) + p.y * sin(a), p.y * cos(a) - p.x * sin(a)); }

    // What a surface of this slope mirrors. (0, 0) is the viewer, 1 straight sideways.
    float3 room(float2 s, float soft) {
        float3 light = 0.27 + 0.66 * smoothstep(-0.05, 1.1, s.y) + 0.22 * smoothstep(0.45, 1.5, -s.y) + 0.52 * exp(-dot(s, s) / 0.04);
        for (int i = 0; i < 5; i++)
            light += lamps[i].power * inside(turned(s - lamps[i].middle, lamps[i].turn), lamps[i].half_, soft) * lamps[i].colour;
        return light;
    }
    // As bright as the render shows it.
    float3 shown(float3 light) { return pow(1 - exp(-1.35 * light), 1 / 2.2); }

    // The enamel mirrors a window: two streaks on every side of the viewer, so one crosses whichever way it tilts.
    // blur: how much the slope changes within a pixel. Grooves finer than that show no streaks.
    float streak(float2 p, float from, float to, float edge) {
        float2 d = smoothstep(from - edge, from + edge, p) * (1 - smoothstep(to - edge, to + edge, p));
        return max(d.x, d.y);
    }
    float window(float2 s, float blur) {
        float2 p = abs(turned(s, 0.42));
        return min(1.0, streak(p, 0.35, 0.47, 0.02 + blur) + 0.7 * streak(p, 0.54, 0.58, 0.01 + blur)) / (1 + 14 * blur);
    }

    fragment float4 shine(Corner in [[stage_in]], constant float2 &turn [[buffer(0)]],
                          texture2d<float> badge [[texture(0)]], texture2d<float> normals [[texture(1)]]) {
        constexpr sampler smooth(filter::linear);
        float4 seen = badge.sample(smooth, in.place), n = normals.sample(smooth, in.place);
        if (seen.a < 0.02 || n.b < 0.25) return 0;
        float2 flat = n.rg / max(n.a, 0.01) * 2 - 1;
        float3 now = float3(flat, sqrt(max(1 - dot(flat, flat), 0.0025)));
        // A pixel on the seam between the two belongs to neither.
        float metal = smoothstep(0.86, 0.97, n.b), enamel = 1 - smoothstep(0.03, 0.12, abs(n.b - 0.5));
        // The viewer is near: the edges of the medal are seen, and mirror, at an angle. More so in the
        // enamel, which is flat: a streak has to cross it, not light all of it at once.
        float2 near = (in.place - 0.5) * float2(1, -1) * mix(0.34, 0.95, enamel);
        float2 before = now.xy / now.z + near;
        // The light travels further than the badge turns.
        float2 a = turn * 1.9;
        now = float3(now.x * cos(a.x) + now.z * sin(a.x), now.y, now.z * cos(a.x) - now.x * sin(a.x));
        now = float3(now.x, now.y * cos(a.y) - now.z * sin(a.y), now.z * cos(a.y) + now.y * sin(a.y));
        float2 after = now.xy / max(now.z, 0.05) + near;

        // Where the surface turns quickly from pixel to pixel, every pixel mirrors more of the room.
        float blur = length(fwidth(before)), soft = 0.07 + 0.8 * blur, steep = smoothstep(0.12, 0.45, sqrt(max(1 - dot(flat, flat), 0.0)));
        float3 light = shown(room(after, soft)) - shown(room(before, soft));
        float3 colour = seen.rgb / max(seen.a, 0.01);
        float3 tint = mix(float3(1), colour / max(max(colour.r, max(colour.g, colour.b)), 0.2), 0.75);
        float3 onMetal = light * tint * steep;
        float3 onEnamel = 0.40 * (1 - colour) * window(after, blur) * smoothstep(0.0, 0.10, length(turn)) + 0.10 * light;
        float3 lit = saturate(colour + onEnamel * enamel + onMetal * metal);

        // The thinnest veil that turns the badge's colour into the lit one: a layer cannot add light without covering.
        float3 veils = max((lit - colour) / max(1 - colour, 0.004), (colour - lit) / max(colour, 0.004));
        float veil = saturate(max(veils.r, max(veils.g, veils.b)));
        return float4(clamp(lit - (1 - veil) * colour, 0.0, veil), veil) * seen.a;
    }
    """
}
