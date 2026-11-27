/// How the zoom enlarges the screen's picture. It can't add detail the screen didn't have; the
/// sharp choices keep edges, like text, crisper than plain smoothing.
enum ZoomUpscaling: String, CaseIterable, Identifiable {
    /// The display's own smoothing between pixels, the cheapest.
    case smooth
    /// Lanczos scaling of just the part shown, then a light sharpen.
    case sharp
    /// The same, sharpened more.
    case sharper
    /// Apple's MetalFX enlarger, from whole pixels of the capture, then Sharper's sharpening.
    case metalFX

    var id: Self { self }

    var title: String {
        switch self {
        case .smooth: String(localized: "Smooth")
        case .sharp: String(localized: "Sharp")
        case .sharper: String(localized: "Sharper")
        case .metalFX: String(localized: "MetalFX")
        }
    }

    /// How the zoom draws its own picture of the part shown; nil leaves it to the display's smoothing.
    var enlargement: ZoomEnlargement? {
        switch self {
        case .smooth: nil
        case .sharp: .lanczos(sharpening: 0.5)
        case .sharper: .lanczos(sharpening: 1.0)
        case .metalFX: .metalFX
        }
    }

    /// The enlargement for one frame. While the part shown moves, MetalFX set to glide draws as
    /// Sharp does, since MetalFX only starts its picture on a whole pixel and would move in steps.
    func enlargement(moving: Bool, motion: MetalFXMotion) -> ZoomEnlargement? {
        guard self == .metalFX, moving, motion == .glides else { return enlargement }
        return Self.sharp.enlargement
    }

    /// What this choice does well, from how it draws.
    var upsides: [String] {
        switch self {
        case .smooth: [String(localized: "No extra work: the display enlarges the picture itself."),
                       String(localized: "No outlines around edges, so photos and shading stay even.")]
        case .sharp: [String(localized: "Text and thin lines stay crisper."),
                      String(localized: "Sharpened lightly, so edges keep their look.")]
        case .sharper: [String(localized: "The crispest text and lines.")]
        case .metalFX: [String(localized: "Apple's own enlarger, then the same edge boost as Sharper."),
                        String(localized: "Almost as crisp as Sharper, and a little closer to the real text.")]
        }
    }

    /// What it costs.
    var downsides: [String] {
        switch self {
        case .smooth: [String(localized: "Text and thin lines look soft, more so the more you zoom.")]
        case .sharp: [String(localized: "Draws its own picture whenever the screen or the zoomed part changes, using more of the graphics chip while zoomed.")]
        case .metalFX: [String(localized: "Thin light or dark outlines can show along edges."),
                        String(localized: "Draws its own picture whenever the screen or the zoomed part changes, using more of the graphics chip while zoomed.")]
        case .sharper: [String(localized: "Thin light or dark outlines can show along edges."),
                        String(localized: "The same extra graphics work as Sharp.")]
        }
    }
}

/// How a sharp choice draws its own picture of the part shown.
enum ZoomEnlargement: Hashable, Sendable {
    /// Lanczos scaling, then an unsharp mask that adds `sharpening` times the picture's difference from a blur of it.
    case lanczos(sharpening: Double)
    /// Apple's MetalFX spatial scaler, from the part rounded to whole pixels of the capture, then
    /// Sharper's unsharp mask.
    case metalFX
}

/// What a MetalFX zoom does while the part it shows moves: zooming in or out, or following the
/// pointer. A temporary setting, while the two are tried side by side.
enum MetalFXMotion: String, CaseIterable, Identifiable {
    /// MetalFX all the time; the picture moves in whole-pixel steps.
    case steps
    /// Sharp while the part moves, MetalFX once it stands still.
    case glides

    var id: Self { self }

    var title: String {
        switch self {
        case .steps: String(localized: "Whole-pixel steps")
        case .glides: String(localized: "Sharp glides")
        }
    }
}
