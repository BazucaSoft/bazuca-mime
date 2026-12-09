import AppKit

/// A phone frame: the picture of the phone, with its screen transparent so the mirror shows through, and where the
/// screen is in it (in the picture's pixels, top-left origin, the same size as the phone's display).
struct FrameArt {
    var image: NSImage
    var pixels: NSSize   // size of the picture
    var screen: CGRect   // the display, in the picture's pixels
}

/// Finds the frame for the connected phone's model, and keeps it in ~/Library/Application Support/Bazuca Mime/frames.
///
/// Sources, best first:
/// - Google Pixel phones: the frames Android Studio's emulator uses, from its open-source repository (AOSP): drawn
///   at the phone's own resolution, with the screen's rounded corners and camera cut-out.
/// - Other phones: Open Device Frame (open-device-frame.vercel.app, MIT), looked up by the name the phone is sold
///   under, then by its model.
/// With neither, mirroring shows in a plain window.
enum FrameStore {
    private static let dir = home + "/Library/Application Support/Bazuca Mime/frames"
    private static let aosp = "https://android.googlesource.com/platform/tools/adt/idea/+/refs/heads/mirror-goog-studio-main/artwork/resources/device-art-resources/"
    private static let odf = "https://open-device-frame.vercel.app"
    /// Below this many pixels across the screen, a frame would look blurry around the mirror. Open Device Frame's are
    /// about 300 across: drawn bigger, their thin bezels only soften a little.
    private static let minScreenWidth: CGFloat = 200

    /// The frame for this phone, or nil. `name` is the one it's sold under ("Xiaomi 15S Pro"), which can differ from
    /// its model (25042PN24C). Blocks while downloading the first time: call it off the main thread.
    static func frame(manufacturer: String, model: String, name: String) -> FrameArt? {
        guard !model.isEmpty else { return nil }  // the phone didn't answer: nothing to look up
        let key = slug(manufacturer + " " + model)
        let folder = dir + "/" + key
        if let art = load(folder) { return art }
        if FileManager.default.fileExists(atPath: folder + "/none") { return nil }  // looked for before, not found
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        offline = false
        let found = (manufacturer.lowercased() == "google" ? fromAOSP(model, folder) : nil)
            ?? fromODF(name, folder) ?? (name == model ? nil : fromODF(model, folder))
        if found == nil, !offline {  // without an answer from the sources, look again next time
            note("No phone frame found for \(manufacturer) \(model).")
            FileManager.default.createFile(atPath: folder + "/none", contents: nil)
        }
        return found
    }

    /// Forget phones without a frame, so they are looked up again (sources add phones over time).
    static func forgetMissing() {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return }
        for n in names where FileManager.default.fileExists(atPath: dir + "/" + n + "/none") {
            try? FileManager.default.removeItem(atPath: dir + "/" + n)
        }
    }

    private static func slug(_ s: String) -> String {
        s.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
            .split(separator: "-").joined(separator: "-")
    }

    // MARK: Cache: frame.png (screen already cut out) and screen.txt ("x y width height")

    private static func load(_ folder: String) -> FrameArt? {
        guard let image = NSImage(contentsOfFile: folder + "/frame.png"),
              let rep = image.representations.first,
              let text = try? String(contentsOfFile: folder + "/screen.txt", encoding: .utf8)
        else { return nil }
        let n = text.split(separator: " ").compactMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard n.count == 4 else { return nil }
        return FrameArt(image: image, pixels: NSSize(width: rep.pixelsWide, height: rep.pixelsHigh),
                        screen: CGRect(x: n[0], y: n[1], width: n[2], height: n[3]))
    }

    private static func save(_ rep: NSBitmapImageRep, screen: CGRect, _ folder: String) -> FrameArt? {
        guard let png = rep.representation(using: .png, properties: [:]),
              (try? png.write(to: URL(fileURLWithPath: folder + "/frame.png"))) != nil,
              (try? "\(Int(screen.minX)) \(Int(screen.minY)) \(Int(screen.width)) \(Int(screen.height))"
                  .write(toFile: folder + "/screen.txt", atomically: true, encoding: .utf8)) != nil
        else { return nil }
        return load(folder)
    }

    // MARK: Sources

    /// A source didn't answer (no network, timeout), as opposed to answering that it has no frame.
    private static var offline = false

    private static func get(_ url: String) -> Data? {
        guard let u = URL(string: url) else { return nil }
        var result: Data?
        var answered = false
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: u) { data, response, _ in
            answered = response != nil
            if (response as? HTTPURLResponse)?.statusCode == 200 { result = data }
            done.signal()
        }.resume()
        if done.wait(timeout: .now() + 20) == .timedOut || !answered { offline = true }
        return result
    }

    /// googlesource serves raw files base64-encoded with ?format=TEXT.
    private static func aospFile(_ device: String, _ name: String) -> Data? {
        get(aosp + device + "/" + name + "?format=TEXT").flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }
    }

    /// "Pixel 9a" → pixel_9a. The layout file says where the display goes on the picture; the picture's screen is
    /// see-through, and the mask adds the display's rounded corners and the camera cut-out.
    private static func fromAOSP(_ model: String, _ folder: String) -> FrameArt? {
        let device = model.lowercased().replacingOccurrences(of: " ", with: "_")
        guard let layoutData = aospFile(device, "layout"), let backData = aospFile(device, "back.webp"),
              let back = NSBitmapImageRep(data: backData) else { return nil }
        let layout = String(decoding: layoutData, as: UTF8.self)
        guard let w = number(layout, after: "display", "width"), let h = number(layout, after: "display", "height"),
              let x = number(layout, after: "part2", "x"), let y = number(layout, after: "part2", "y") else { return nil }
        let screen = CGRect(x: x, y: y, width: w, height: h)

        let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: back.pixelsWide, pixelsHigh: back.pixelsHigh,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
        let full = NSRect(x: 0, y: 0, width: back.pixelsWide, height: back.pixelsHigh)
        back.draw(in: full)
        if let maskData = aospFile(device, "mask.webp"), let mask = NSBitmapImageRep(data: maskData) {
            // Bitmap drawing has its origin at the bottom left; the layout's is at the top left.
            mask.draw(in: NSRect(x: x, y: CGFloat(back.pixelsHigh) - y - h, width: w, height: h))
        }
        NSGraphicsContext.restoreGraphicsState()
        note("Phone frame for \(model) from Android Studio's device art.")
        return save(out, screen: screen, folder)
    }

    /// The number after `key` in the block that starts at `block` (the layout file's simple nested format).
    private static func number(_ text: String, after block: String, _ key: String) -> CGFloat? {
        guard let start = text.range(of: block) else { return nil }
        let rest = text[start.upperBound...]
        for line in rest.split(separator: "\n") {
            let parts = line.split(separator: " ")
            if parts.count == 2, parts[0] == key, let v = Double(parts[1]) { return CGFloat(v) }
        }
        return nil
    }

    private static func fromODF(_ model: String, _ folder: String) -> FrameArt? {
        let q = model.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? model
        guard let data = get(odf + "/api/v1/resolve?model=" + q),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let match = json["match"] as? [String: Any],
              let images = match["images"] as? [String: Any], let path = images["frontOff"] as? String,
              let imageData = get(odf + path), let rep = NSBitmapImageRep(data: imageData),
              let screen = transparentScreen(rep), screen.width >= minScreenWidth
        else { return nil }
        note("Phone frame for \(model) from Open Device Frame.")
        return save(rep, screen: screen, folder)
    }

    /// The see-through screen of a frame picture: the clear area around the middle, measured across the middle row,
    /// and up and down a column a quarter of the way in (the middle column would run into the camera cut-out). It
    /// takes in the bezel's smoothed inner edge, a pixel or two partly see-through, so the mirror shows through it
    /// rather than what's behind the window.
    private static func transparentScreen(_ rep: NSBitmapImageRep) -> CGRect? {
        let w = rep.pixelsWide, h = rep.pixelsHigh
        func alpha(_ x: Int, _ y: Int) -> CGFloat { rep.colorAt(x: x, y: y)?.alphaComponent ?? 1 }
        func screen(_ x: Int, _ y: Int) -> Bool { alpha(x, y) < 0.9 }  // the bezel itself is 0.95 or more
        let cx = w / 2, cy = h / 2
        guard alpha(cx, cy) < 0.05 else { return nil }
        var l = cx, r = cx
        while l > 0, screen(l - 1, cy) { l -= 1 }
        while r < w - 1, screen(r + 1, cy) { r += 1 }
        let x = l + (r - l) / 4
        var t = cy, b = cy
        while t > 0, screen(x, t - 1) { t -= 1 }
        while b < h - 1, screen(x, b + 1) { b += 1 }
        return CGRect(x: l, y: t, width: r - l + 1, height: b - t + 1)
    }
}
