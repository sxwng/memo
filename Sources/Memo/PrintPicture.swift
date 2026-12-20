import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Makes pictures fit for a PDF. Photos have far more detail than a page can show, and would make the PDF huge and slow
/// to save. The file in imgs is only read.
enum PrintPicture {
    /// The text on a page is 7 inches wide, so this is about 290 dots an inch: as sharp as print gets.
    static let width = 2000

    /// A smaller version and its type, or nil when the picture is best used as it is.
    static func smaller(_ data: Data) -> (data: Data, type: String)? {
        // Not a picture ImageIO knows (SVG), or a moving one: as it is.
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary), CGImageSourceGetCount(source) == 1,
              let format = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else { return nil }
        // Phones save photos lying on their side, with a note to turn them; that is done here.
        let onSide = (5...8).contains(info[kCGImagePropertyOrientation] as? Int ?? 1)
        let shownWidth = onSide ? h : w, clear = info[kCGImagePropertyHasAlpha] as? Bool ?? false
        // A PDF can hold a JPEG as it is. Other photo formats would be stored unpacked, many times larger.
        let photo = [.jpeg, .heic, .heif, .webP, UTType("public.avif")].contains(format)
        guard shownWidth > width || (photo && format != .jpeg && !clear) else { return nil }
        let scale = min(1, Double(width) / Double(shownWidth))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int((Double(max(w, h)) * scale).rounded(.up)),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        // Drawings and screenshots stay exact, so their text stays sharp; so does anything see-through.
        let type: UTType = photo && !clear ? .jpeg : .png, result = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(result, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? (result as Data, type.preferredMIMEType!) : nil
    }
}
