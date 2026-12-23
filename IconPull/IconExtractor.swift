import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct ExtractedIcon: Identifiable, Sendable {
    let url: URL
    let label: String
    let width: Int
    let height: Int
    var id: URL { url }
}

struct ExtractionResult: Sendable {
    let appName: String
    let folder: URL
    let icons: [ExtractedIcon]
}

enum IconExtractor {
    enum Failure: LocalizedError {
        case noApp, noIcons(String), cannotEncode
        var errorDescription: String? {
            switch self {
            case .noApp: "No app was found inside this IPA."
            case .noIcons(let name): "No icons could be read from \(name)."
            case .cannotEncode: "An icon couldn't be saved as PNG."
            }
        }
    }

    /// One icon declared in Info.plist: an asset catalog name, loose file prefixes, or both.
    private struct Declared {
        var label: String
        var assetName: String?
        var files: Set<String> = []
    }

    /// Writes every icon to `<root>/<app name>/icon-n.png`, primary icon first.
    static func extract(ipa: URL, into root: URL) throws -> ExtractionResult {
        let zip = try ZipArchive(url: ipa)
        guard let plistEntry = zip.entries.first(where: {
            let p = $0.path.split(separator: "/", omittingEmptySubsequences: false)
            return p.count == 3 && p[0] == "Payload" && p[1].hasSuffix(".app") && p[2] == "Info.plist"
        }) else { throw Failure.noApp }
        let appPrefix = String(plistEntry.path.dropLast("Info.plist".count))
        guard let info = try PropertyListSerialization.propertyList(
            from: zip.read(plistEntry), format: nil) as? [String: Any] else { throw Failure.noApp }

        let bundleName = String(appPrefix.dropFirst("Payload/".count).dropLast(".app/".count))
        let appName = [info["CFBundleDisplayName"], info["CFBundleName"], bundleName]
            .compactMap { ($0 as? String).map(folderName) }.first { !$0.isEmpty } ?? "App"

        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        var written: [(file: URL, label: String, width: Int, height: Int)] = []
        func save(_ image: CGImage, label: String, original: Data? = nil) throws {
            let url = staging.appendingPathComponent("icon-\(written.count + 1).png")
            if let original { try original.write(to: url) } else { try writePNG(image, to: url) }
            written.append((url, label, image.width, image.height))
        }

        let declared = declaredIcons(info)

        // Asset catalog: holds the largest (up to 1024px) artwork.
        var fromCatalog: [String: [CatalogIcon]] = [:]
        if let car = zip.entries.first(where: { $0.path == appPrefix + "Assets.car" }) {
            let carURL = staging.appendingPathComponent("Assets.car")
            try zip.extract(car, to: carURL)
            for icon in CatalogReader.iconsInCatalog(at: carURL, names: Set(declared.compactMap(\.assetName))) {
                fromCatalog[icon.name, default: []].append(icon)
            }
        }

        let rootFiles = zip.entries.filter {
            $0.path.hasPrefix(appPrefix) && !$0.path.dropFirst(appPrefix.count).contains("/")
                && $0.path.lowercased().hasSuffix(".png")
        }
        for icon in declared {
            if let name = icon.assetName, let images = fromCatalog.removeValue(forKey: name) {
                for image in images {
                    let look = image.appearance.isEmpty ? "" : " (\(image.appearance))"
                    try save(image.image, label: icon.label + look)
                }
                continue
            }
            // Legacy icons shipped as loose PNGs: keep the largest of the set.
            let candidates = rootFiles.filter { entry in
                icon.files.contains(baseName(String(entry.path.dropFirst(appPrefix.count))))
            }
            if let best = try largest(candidates, in: zip) {
                try save(best.image, label: icon.label, original: best.original)
            }
        }
        // Icons in the catalog that Info.plist doesn't mention.
        for name in fromCatalog.keys.sorted() {
            for image in fromCatalog[name]! {
                let look = image.appearance.isEmpty ? "" : " (\(image.appearance))"
                try save(image.image, label: name + look)
            }
        }
        // App Store artwork some older IPAs carry at the archive root.
        let artwork = zip.entries.filter { ["iTunesArtwork", "iTunesArtwork@2x"].contains($0.path) }
        if let best = try largest(artwork, in: zip) {
            try save(best.image, label: "App Store artwork", original: best.original)
        }
        guard !written.isEmpty else { throw Failure.noIcons(appName) }

        // Only touch the destination once everything decoded; replace a previous export.
        let folder = root.appendingPathComponent(appName, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for old in try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        where old.lastPathComponent.range(of: #"^icon-[0-9]+\.png$"#, options: .regularExpression) != nil {
            try fm.removeItem(at: old)
        }
        let icons = try written.map { item in
            let destination = folder.appendingPathComponent(item.file.lastPathComponent)
            try fm.moveItem(at: item.file, to: destination)
            return ExtractedIcon(url: destination, label: item.label, width: item.width, height: item.height)
        }
        return ExtractionResult(appName: appName, folder: folder, icons: icons)
    }

    // MARK: - Info.plist

    private static func declaredIcons(_ info: [String: Any]) -> [Declared] {
        var primary = Declared(label: "Primary")
        var alternates: [String: Declared] = [:]

        func merge(_ dict: [String: Any], into icon: inout Declared) {
            if icon.assetName == nil { icon.assetName = dict["CFBundleIconName"] as? String }
            icon.files.formUnion((dict["CFBundleIconFiles"] as? [String] ?? []).map(baseName))
        }

        merge(info, into: &primary)
        if let file = info["CFBundleIconFile"] as? String { primary.files.insert(baseName(file)) }
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            guard let icons = info[key] as? [String: Any] else { continue }
            if let dict = icons["CFBundlePrimaryIcon"] as? [String: Any] { merge(dict, into: &primary) }
            for (name, value) in icons["CFBundleAlternateIcons"] as? [String: Any] ?? [:] {
                guard let dict = value as? [String: Any] else { continue }
                var icon = alternates[name] ?? Declared(label: name)
                merge(dict, into: &icon)
                alternates[name] = icon
            }
        }
        if primary.assetName == nil && primary.files.isEmpty { primary.files = ["Icon"] }
        return [primary] + alternates.keys.sorted().map { alternates[$0]! }
    }

    /// "AppIcon60x60@2x~ipad.png" -> "AppIcon60x60"
    private static func baseName(_ file: String) -> String {
        var name = file
        if name.lowercased().hasSuffix(".png") { name.removeLast(4) }
        for suffix in ["~ipad", "~iphone", "@2x", "@3x"] where name.hasSuffix(suffix) {
            name.removeLast(suffix.count)
        }
        return name
    }

    /// App names are untrusted: make them a single, visible path component.
    private static func folderName(_ name: String) -> String {
        let cleaned = name.components(separatedBy: CharacterSet(charactersIn: "/\\:").union(.controlCharacters))
            .joined(separator: "-")
        let trimmed = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespacesAndNewlines))
        return String(trimmed.prefix(60))
    }

    // MARK: - Images

    private static func largest(_ entries: [ZipArchive.Entry], in zip: ZipArchive) throws
        -> (image: CGImage, original: Data?)? {
        var best: (image: CGImage, original: Data?)?
        for entry in entries {
            let data = try zip.read(entry)
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  image.width > best?.image.width ?? 0 else { continue }
            // Ordinary PNGs are kept byte-for-byte. Apple's "CgBI" PNGs only open on
            // Apple platforms, so those (and JPEG artwork) are re-encoded.
            let isPNG = data.starts(with: [0x89, 0x50, 0x4E, 0x47])
            let isCgBI = data.dropFirst(12).starts(with: Array("CgBI".utf8))
            best = (image, isPNG && !isCgBI ? data : nil)
        }
        return best
    }

    private static func writePNG(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw Failure.cannotEncode }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw Failure.cannotEncode }
    }
}
