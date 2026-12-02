import Foundation
import ImageIO

struct IdleArtworkCrop: Codable, Equatable, Sendable {
    var scale: CGFloat = 1
    var x: CGFloat = 0
    var y: CGFloat = 0
    var corner: CGFloat = 0.18

    func imageRect(for imageSize: CGSize, side: CGFloat) -> CGRect {
        let factor = side / min(imageSize.width, imageSize.height) * min(3, max(1, scale))
        let width = max(side, imageSize.width * factor)
        let height = max(side, imageSize.height * factor)
        return CGRect(
            x: (width - side) * (bounded(x) - 1) / 2,
            y: (height - side) * (bounded(y) - 1) / 2,
            width: width,
            height: height
        )
    }

    func panned(by translation: CGSize, imageSize: CGSize, side: CGFloat) -> Self {
        let rect = imageRect(for: imageSize, side: side)
        var crop = self
        let travelX = rect.width - side
        let travelY = rect.height - side
        if travelX > 0 { crop.x = bounded(x + 2 * translation.width / travelX) }
        if travelY > 0 { crop.y = bounded(y + 2 * translation.height / travelY) }
        return crop
    }

    private func bounded(_ value: CGFloat) -> CGFloat { min(1, max(-1, value)) }
}

struct IdleArtworkPhotoStore: Sendable {
    static let shared = Self(
        directory: URL.applicationSupportDirectory.appending(path: "boringNotch/IdleArtwork", directoryHint: .isDirectory)
    )

    let directory: URL

    func originalURL(_ id: UUID) -> URL {
        directory.appending(path: id.uuidString, directoryHint: .notDirectory)
    }

    func preview(_ id: UUID) -> CGImage? { Self.preview(at: originalURL(id)) }

    func importOriginal(from source: URL) throws -> UUID {
        let file = source.resolvingSymlinksInPath()
        guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let id = UUID()
        let destination = originalURL(id)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            try FileManager.default.copyItem(at: file, to: destination)
            guard Self.preview(at: destination, maxSize: 64) != nil else {
                throw CocoaError(.fileReadCorruptFile)
            }
        } catch {
            removeOriginal(id)
            throw error
        }
        return id
    }

    func removeOriginal(_ id: UUID) { try? FileManager.default.removeItem(at: originalURL(id)) }

    static func preview(at url: URL, maxSize: Int = 1_600) -> CGImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
