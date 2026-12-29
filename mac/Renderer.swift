import Foundation
import Metal
import simd

/// What part of the image is shown, and how.
struct ViewState: Equatable {
    var centre = SIMD2<Float>(0, 0)  // Image point in the middle of the view
    var zoom: Float = 1              // Screen pixels per image pixel
    var exposure: Float = 0          // Stops
    var channel = -1                 // -1: colour, else one channel as grey
    var flagMask: UInt32 = 0
    var highDynamicRange = true
    var showMask = false
}

/// Draws a float image with Metal. Values stay linear floats up to the last step, so
/// exposure and colour conversion are exact at any zoom.
final class Renderer: @unchecked Sendable {  // Off the main thread, only prepare() is used
    static let format = MTLPixelFormat.rgba16Float

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let drawing: MTLRenderPipelineState
    private let halving, halvingFlags: MTLComputePipelineState
    private let smooth: MTLSamplerState
    private let noFlags, noMask: MTLTexture
    private var picture, flags, mask: MTLTexture?
    private var toScreen = matrix_identity_float3x3

    /// An image in graphics memory, ready to be shown.
    struct Prepared: @unchecked Sendable {  // Nothing writes to its textures any more
        fileprivate let picture: MTLTexture, flags: MTLTexture?
        fileprivate let toScreen: simd_float3x3
    }

    // Same layout as in the shader.
    private struct Uniforms {
        var toScreen: simd_float3x3
        var viewSize, centre: SIMD2<Float>
        var zoom, gain: Float
        var channel: Int32
        var flagMask: UInt32
        var highlightLimit: Float
    }

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw Failure("This Mac has no Metal graphics.") }
        self.device = device
        self.queue = queue
        let options = MTLCompileOptions()
        options.mathMode = .safe  // Keeps isfinite()
        let library = try device.makeLibrary(source: Self.shaders, options: options)
        let drawing = MTLRenderPipelineDescriptor()
        drawing.vertexFunction = library.makeFunction(name: "cover")
        drawing.fragmentFunction = library.makeFunction(name: "show")
        drawing.colorAttachments[0].pixelFormat = Self.format
        self.drawing = try device.makeRenderPipelineState(descriptor: drawing)
        halving = try device.makeComputePipelineState(function: library.makeFunction(name: "halve")!)
        halvingFlags = try device.makeComputePipelineState(function: library.makeFunction(name: "halveFlags")!)
        let sampler = MTLSamplerDescriptor()
        let filter: MTLSamplerMinMagFilter = device.supports32BitFloatFiltering ? .linear : .nearest
        (sampler.minFilter, sampler.magFilter) = (filter, filter)
        sampler.mipFilter = device.supports32BitFloatFiltering ? .linear : .nearest
        smooth = device.makeSamplerState(descriptor: sampler)!
        func empty(_ format: MTLPixelFormat) -> MTLTexture {
            let texture = device.makeTexture(descriptor: .texture2DDescriptor(pixelFormat: format, width: 1, height: 1, mipmapped: false))!
            texture.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: [UInt32(0)], bytesPerRow: 4)
            return texture
        }
        noFlags = empty(.r32Uint)
        noMask = empty(.r8Uint)
    }

    private func texture(_ format: MTLPixelFormat, _ width: Int, _ height: Int, mipmapped: Bool) throws -> MTLTexture {
        guard max(width, height) <= 16384 else { throw Failure("Images above 16384 pixels on a side cannot be shown.") }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: mipmapped)
        descriptor.usage = [.shaderRead, .shaderWrite]
        guard let texture = device.makeTexture(descriptor: descriptor) else { throw Failure("Not enough graphics memory for this image.") }
        return texture
    }

    func setImage(_ image: LoadedImage?) throws { show(try image.map(prepare)) }

    func show(_ image: Prepared?) {
        (picture, flags, mask) = (image?.picture, image?.flags, nil)
        toScreen = image?.toScreen ?? matrix_identity_float3x3
    }

    /// Copies an image to graphics memory. Works on any thread, as it changes nothing here.
    func prepare(_ image: LoadedImage) throws -> Prepared {
        let whole = MTLRegionMake2D(0, 0, image.width, image.height)
        let picture = try texture(.rgba32Float, image.width, image.height, mipmapped: true)
        picture.replace(region: whole, mipmapLevel: 0, withBytes: image.pixels, bytesPerRow: 16 * image.width)
        var flags: MTLTexture?
        if let source = image.flags {
            flags = try texture(.r32Uint, image.width, image.height, mipmapped: true)
            flags?.replace(region: whole, mipmapLevel: 0, withBytes: source, bytesPerRow: 4 * image.width)
        }
        // Each smaller level is the mean of the light, and carries every flag below it.
        guard let commands = queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else { throw Failure("Metal did not start.") }
        for (texture, pipeline) in [(picture as MTLTexture?, halving), (flags, halvingFlags)] {
            guard let texture else { continue }
            encoder.setComputePipelineState(pipeline)
            for level in stride(from: 1, to: texture.mipmapLevelCount, by: 1) {
                func view(_ level: Int) -> MTLTexture? { texture.makeTextureView(pixelFormat: texture.pixelFormat, textureType: .type2D, levels: level..<level + 1, slices: 0..<1) }
                encoder.setTexture(view(level - 1), index: 0)
                encoder.setTexture(view(level), index: 1)
                encoder.dispatchThreads(MTLSize(width: max(1, texture.width >> level), height: max(1, texture.height >> level), depth: 1),
                                        threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            }
        }
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw error }
        return Prepared(picture: picture, flags: flags, toScreen: image.toScreen)
    }

    func setMask(_ source: Mask?) throws {
        mask = try source.map { try texture(.r8Uint, $0.width, $0.height, mipmapped: false) }
        if let source { update(source, Mask.Region(x0: 0, y0: 0, x1: source.width, y1: source.height)) }
    }

    func update(_ source: Mask, _ region: Mask.Region) {
        guard !region.isEmpty else { return }
        source.data.withUnsafeBytes {
            mask?.replace(region: MTLRegionMake2D(region.x0, region.y0, region.x1 - region.x0, region.y1 - region.y0), mipmapLevel: 0,
                          withBytes: $0.baseAddress! + region.y0 * source.width + region.x0, bytesPerRow: source.width)
        }
    }

    /// Draws into `target`, whose colour space is linear extended Rec.709. Commits when
    /// `present` is given a drawable, and waits otherwise.
    func draw(_ state: ViewState, into target: MTLTexture, present drawable: MTLDrawable? = nil) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0.0086, green: 0.0086, blue: 0.0086, alpha: 1)
        guard let commands = queue.makeCommandBuffer(), let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        if let picture {
            var uniforms = Uniforms(toScreen: toScreen, viewSize: SIMD2(Float(target.width), Float(target.height)), centre: state.centre,
                                    zoom: state.zoom, gain: exp2(state.exposure), channel: Int32(state.channel), flagMask: state.flagMask,
                                    highlightLimit: state.highDynamicRange ? .greatestFiniteMagnitude : 1)
            encoder.setRenderPipelineState(drawing)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.setFragmentBytes(Flag.all.map { SIMD4($0.colour, 1) }, length: 16 * Flag.all.count, index: 1)
            encoder.setFragmentTexture(picture, index: 0)
            encoder.setFragmentTexture(flags ?? noFlags, index: 1)
            encoder.setFragmentTexture(state.showMask ? mask ?? noMask : noMask, index: 2)
            encoder.setFragmentSamplerState(smooth, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        encoder.endEncoding()
        commands.commit()
        if let drawable {
            commands.waitUntilScheduled()
            drawable.present()  // Within the view's own transaction, so resizing does not flicker
        } else { commands.waitUntilCompleted() }
    }

    private static let shaders = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float3x3 toScreen;
        float2 viewSize, centre;
        float zoom, gain;
        int channel;
        uint flagMask;
        float highlightLimit;
    };

    vertex float4 cover(uint i [[vertex_id]]) { return float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1); }

    static float3 linear(float3 c) { return select(pow((c + 0.055) / 1.055, 2.4), c / 12.92, c <= 0.04045); }

    fragment float4 show(float4 at [[position]], constant Uniforms& u [[buffer(0)]], constant float4* flagColours [[buffer(1)]],
                         texture2d<float> image [[texture(0)]], texture2d<uint> flags [[texture(1)]],
                         texture2d<uint> mask [[texture(2)]], sampler smooth [[sampler(0)]]) {
        const float2 size(image.get_width(), image.get_height());
        const float2 p = (at.xy - 0.5 * u.viewSize) / u.zoom + u.centre;
        if (any(p < 0) || any(p >= size)) discard_fragment();
        const float level = clamp(-log2(u.zoom), 0.0, float(image.get_num_mip_levels() - 1));
        float3 c = u.zoom >= 1 ? image.read(uint2(p)).rgb : image.sample(smooth, p / size, metal::level(level)).rgb;
        c = u.channel < 0 ? u.toScreen * c : float3(c[u.channel]);
        c = min(select(float3(0), c * u.gain, isfinite(c)), u.highlightLimit);
        if (u.flagMask) {
            const uint l = min(uint(level), flags.get_num_mip_levels() - 1);
            const uint2 limit(flags.get_width(l) - 1, flags.get_height(l) - 1);
            const uint f = flags.read(min(uint2(p / size * float2(flags.get_width(l), flags.get_height(l))), limit), l).r & u.flagMask;
            if (f) c = mix(c, linear(flagColours[ctz(f)].rgb), 0.85);
        }
        if (mask.get_width() == image.get_width())
            if (const float strength = mask.read(uint2(p)).r / 255.0; strength > 0) c = mix(min(c, 1.0), linear(float3(1, 0.6, 0)), 0.6 * strength);
        return float4(c, 1);
    }

    // Source pixels under one pixel of the next level; the last one covers an odd edge.
    #define COVERED uint2 last = min(to * 2 + 1 + uint2((from.get_width() & 1) && to.x + 1 == next.get_width(), \\
        (from.get_height() & 1) && to.y + 1 == next.get_height()), uint2(from.get_width(), from.get_height()) - 1)

    kernel void halve(texture2d<float> from [[texture(0)]], texture2d<float, access::write> next [[texture(1)]], uint2 to [[thread_position_in_grid]]) {
        COVERED;
        float4 sum = 0;
        for (uint y = to.y * 2; y <= last.y; ++y)
            for (uint x = to.x * 2; x <= last.x; ++x) {
                const float4 value = from.read(uint2(x, y));
                sum += float4(select(float3(0), value.rgb, isfinite(value.rgb)), 1);
            }
        next.write(float4(sum.rgb / sum.w, 1), to);
    }

    kernel void halveFlags(texture2d<uint> from [[texture(0)]], texture2d<uint, access::write> next [[texture(1)]], uint2 to [[thread_position_in_grid]]) {
        COVERED;
        uint all = 0;
        for (uint y = to.y * 2; y <= last.y; ++y)
            for (uint x = to.x * 2; x <= last.x; ++x) all |= from.read(uint2(x, y)).r;
        next.write(uint4(all), to);
    }
    """
}
