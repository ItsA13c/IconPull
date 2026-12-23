// Runs the app's real extractor inside the iOS simulator against synthetic IPAs.
import CoreGraphics
import Foundation
import ImageIO

var failures = 0
func check(_ ok: Bool, _ message: String) {
    print(ok ? "  ok   " : "  FAIL ", message)
    if !ok { failures += 1 }
}

func center(_ url: URL) -> (type: String, width: Int, rgb: [Int])? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    let p = context.data!.assumingMemoryBound(to: UInt8.self)
    return (CGImageSourceGetType(source)! as String, image.width, [Int(p[0]), Int(p[1]), Int(p[2])])
}

// label -> (pixel width, colour; nil = don't check, artwork is rendered by Xcode)
let expected: [String: (Int, [Int]?)] = [
    "Primary": (1024, [220, 30, 30]), "Primary (Dark)": (1024, [30, 30, 120]),
    "Primary (Tinted)": (1024, [128, 128, 128]), "AltIcon": (1024, [30, 200, 60]),
    "GlassIcon": (1024, nil), "GlassIcon (Dark)": (1024, nil), "GlassIcon (Tinted)": (1024, nil),
    "Loose": (180, [150, 40, 200]), "App Store artwork": (512, [0, 90, 90]),
]

let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
for path in CommandLine.arguments.dropFirst() {
    print(path)
    let folder = root.appendingPathComponent("Demo- A-B")
    do {
        let result = try IconExtractor.extract(ipa: URL(fileURLWithPath: path), into: root)
        // Leftovers of an older export go away; the user's own files stay.
        try Data().write(to: folder.appendingPathComponent("icon-99.png"))
        try Data().write(to: folder.appendingPathComponent("mine.png"))
        let icons = try IconExtractor.extract(ipa: URL(fileURLWithPath: path), into: root).icons
        check(result.folder.path == folder.path, "folder is \(result.folder.lastPathComponent)")
        check(icons.map(\.url.lastPathComponent) == (1...max(1, icons.count)).map { "icon-\($0).png" }, "named icon-n.png")
        let onDisk = try Set(FileManager.default.contentsOfDirectory(atPath: folder.path))
        check(onDisk == Set(icons.map(\.url.lastPathComponent)).union(["mine.png"]), "folder contents")
        check(icons.first?.label == "Primary", "primary icon first")
        check(Set(icons.map(\.label)) == Set(expected.keys) && icons.count == expected.count,
              "found \(icons.map(\.label))")
        for icon in icons {
            guard let want = expected[icon.label], let got = center(icon.url) else {
                check(false, "\(icon.label) readable"); continue
            }
            let colour = want.1.map { zip($0, got.rgb).allSatisfy { abs($0 - $1) <= 6 } } ?? true
            check(got.type == "public.png" && got.width == want.0 && icon.width == want.0 && colour,
                  "\(icon.url.lastPathComponent) \(icon.label) \(got)")
        }
    } catch { check(false, "\(error)") }
}

let junk = root.appendingPathComponent("junk.ipa")
try Data(repeating: 7, count: 5000).write(to: junk)
do { _ = try IconExtractor.extract(ipa: junk, into: root); check(false, "junk rejected") }
catch { check(true, "junk rejected: \(error.localizedDescription)") }
let cut = root.appendingPathComponent("cut.ipa")
var bytes = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
bytes.removeSubrange(0..<4000)
try bytes.write(to: cut)
do { _ = try IconExtractor.extract(ipa: cut, into: root); check(false, "damaged IPA rejected") }
catch { check(true, "damaged IPA rejected: \(error.localizedDescription)") }

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
