import AppKit

/// Makes captured pictures into PNG files and hands them over, one at a time and in the order they were captured.
///
/// A 4K picture takes a tenth of a second to make, so that happens away from the main thread. A small picture would be
/// ready before a big one taken just before it and end up under it on the clipboard, so each waits for the one before.
@MainActor
final class LaserShotDeliveries {
    static let shared = LaserShotDeliveries()

    private final class Picture {
        let image: CGImage
        /// Copies, saves and opens the PNG, as its shot asks.
        let handOver: @MainActor (Data) throws -> Void

        init(image: CGImage, handOver: @escaping @MainActor (Data) throws -> Void) {
            (self.image, self.handOver) = (image, handOver)
        }
    }

    /// Pictures not handed over yet, oldest first.
    private var waiting: [Picture] = []
    private var last: Task<Void, any Error>?

    var isEmpty: Bool { waiting.isEmpty }

    /// Returns once `image` is handed over, and throws what went wrong with it. One that fails doesn't hold up the next.
    func add(_ image: CGImage, handOver: @escaping @MainActor (Data) throws -> Void) async throws {
        let picture = Picture(image: image, handOver: handOver), before = last
        waiting.append(picture)
        let next = Task {
            _ = await before?.result
            let png = await Self.pngElsewhere(of: image)
            // Gone when quitting finished it meanwhile.
            guard let index = waiting.firstIndex(where: { $0 === picture }) else { return }
            waiting.remove(at: index)
            guard let png else { throw LaserShot.Failure.noImage }
            try picture.handOver(png)
        }
        last = next
        try await next.value
    }

    /// Hands over whatever is still waiting, there and then: the app is quitting. Waiting for the tasks instead could hang,
    /// since quitting can itself run in one (as it does to install an update) and holds the main thread until it's over.
    func finishNow() {
        let pictures = waiting
        waiting = []
        for picture in pictures {
            guard let png = Self.png(of: picture.image) else { continue }
            try? picture.handOver(png)
        }
    }

    @concurrent private nonisolated static func pngElsewhere(of image: CGImage) async -> Data? { png(of: image) }

    private nonisolated static func png(of image: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
}
