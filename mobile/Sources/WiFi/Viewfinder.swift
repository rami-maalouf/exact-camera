import Foundation
import ImageIO
import Observation

@MainActor @Observable final class Viewfinder {
    private(set) var image: CGImage?
    private(set) var unavailable = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    func start(_ link: any CameraLink) {
        stop()
        let token = generation
        task = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                do {
                    let bytes = try await link.frame()
                    let frame = try await Self.decode(bytes)
                    guard let self, self.generation == token, !Task.isCancelled else { return }
                    self.image = frame
                    failures = 0
                } catch {
                    guard let self, self.generation == token, !Task.isCancelled else { return }
                    self.image = nil
                    failures += 1
                    if failures >= 3 {
                        self.unavailable = true
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(600 * failures))
                }
            }
        }
    }

    func stop() {
        generation += 1
        task?.cancel()
        task = nil
        image = nil
        unavailable = false
    }

    nonisolated private static func decode(_ data: Data) async throws -> CGImage {
        // one bounded decode at a time provides back pressure instead of a queue
        // of old images. live video never goes to the photo library or disk.
        try autoreleasepool {
            guard data.count <= 8 << 20,
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = info[kCGImagePropertyPixelWidth] as? Int,
                  let height = info[kCGImagePropertyPixelHeight] as? Int,
                  width > 0, height > 0, width <= 4096, height <= 4096,
                  let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
            else { throw CameraError.invalidPreview }
            return image
        }
    }
}
