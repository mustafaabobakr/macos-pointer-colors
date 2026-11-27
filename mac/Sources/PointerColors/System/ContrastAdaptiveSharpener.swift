// The kernel below ports the sharpen-only path (CasFilter's noScaling branch, default options) of
// AMD FidelityFX Contrast Adaptive Sharpening 1.20190610, ffx_cas.h, from
// https://github.com/GPUOpen-Effects/FidelityFX-CAS, under this license:
//
// Copyright (c) 2017-2019 Advanced Micro Devices, Inc. All rights reserved.
// -------
// Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation
// files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy,
// modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the
// Software is furnished to do so, subject to the following conditions:
// -------
// The above copyright notice and this permission notice shall be included in all copies or substantial portions of the
// Software.
// -------
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE
// WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.  IN NO EVENT SHALL THE AUTHORS OR
// COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE,
// ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
import Metal

/// Sharpens a picture on the graphics chip with AMD's Contrast Adaptive Sharpening: each pixel is
/// sharpened by how much room its neighbours leave, so an edge that already runs from dark to light,
/// like text, is sharpened less and gets fewer outlines than an unsharp mask gives it.
///
/// Colors pass through untouched: it works on the pixels' own values, with no color management.
@MainActor
final class ContrastAdaptiveSharpener {
    private let pipeline: MTLComputePipelineState

    init?(device: MTLDevice) {
        guard let library = try? device.makeLibrary(source: Self.source, options: nil),
              let function = library.makeFunction(name: "contrastAdaptiveSharpen"),
              let pipeline = try? device.makeComputePipelineState(function: function) else { return nil }
        self.pipeline = pipeline
    }

    /// Encodes `source` sharpened by `sharpness` (0 lightest, 1 strongest) into `target`, the same size
    /// and writable by a shader.
    func encode(_ source: MTLTexture, sharpness: Float, into target: MTLTexture, on buffer: MTLCommandBuffer) {
        guard let encoder = buffer.makeComputeCommandEncoder() else { return }
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(source, index: 0)
        encoder.setTexture(target, index: 1)
        // CasSetup: sharp = -1 / lerp(8, 5, saturate(sharpness)).
        var peak = -1 / (8 + (5 - 8) * min(max(sharpness, 0), 1))
        encoder.setBytes(&peak, length: MemoryLayout<Float>.size, index: 0)
        let group = MTLSize(width: 16, height: 16, depth: 1)
        encoder.dispatchThreads(MTLSize(width: target.width, height: target.height, depth: 1), threadsPerThreadgroup: group)
        encoder.endEncoding()
    }

    /// CasFilter's noScaling branch with its default options (no CAS_BETTER_DIAGONALS, no CAS_SLOW:
    /// the green weight for all channels), with exact square roots and reciprocals in place of the
    /// approximate ones. An all-black neighbourhood gets no sharpening, as AMD's approximate
    /// reciprocal gives there; an exact 0 / 0 would be NaN.
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    static float3 casLoad(texture2d<float, access::read> t, int2 p, int2 last) {
        return t.read(uint2(clamp(p, int2(0), last))).rgb;
    }

    kernel void contrastAdaptiveSharpen(texture2d<float, access::read> source [[texture(0)]],
                                        texture2d<float, access::write> target [[texture(1)]],
                                        constant float& peak [[buffer(0)]],
                                        uint2 gid [[thread_position_in_grid]]) {
        if (gid.x >= target.get_width() || gid.y >= target.get_height()) return;
        int2 p = int2(gid), last = int2(source.get_width() - 1, source.get_height() - 1);
        float3 b = casLoad(source, p + int2(0, -1), last);
        float3 d = casLoad(source, p + int2(-1, 0), last);
        float3 e = casLoad(source, p, last);
        float3 f = casLoad(source, p + int2(1, 0), last);
        float3 h = casLoad(source, p + int2(0, 1), last);
        float3 lowest = min(min(min(d, e), f), min(b, h));
        float3 highest = max(max(max(d, e), f), max(b, h));
        float3 amp = sqrt(saturate(min(lowest, 1.0 - highest) / max(highest, 1e-6)));
        float w = amp.g * peak;
        float3 sharpened = saturate((b * w + d * w + f * w + h * w + e) / (1.0 + 4.0 * w));
        target.write(float4(sharpened, 1.0), gid);
    }
    """
}
