// Floating preview card for the oil.nvim Quick Look mapping.
//
// A regular window needs its app activated, which steals keyboard focus the way
// qlmanage does. This panel is borderless, floating and non-activating, so it
// sits above the editor while the editor keeps focus and clicks.
//
// Close one by hand with: pkill -f qpreview-panel
// Build: swiftc -O qpreview-panel.swift -o <cache>/qpreview-panel
// Debug: qpreview-panel --render out.png image.png   (draws instead of showing)
import Cocoa

var imagePath: String?
var renderOut: String?
var index = 1
while index < CommandLine.arguments.count {
    if CommandLine.arguments[index] == "--render", index + 1 < CommandLine.arguments.count {
        renderOut = CommandLine.arguments[index + 1]
        index += 2
    } else {
        imagePath = CommandLine.arguments[index]
        index += 1
    }
}

guard let path = imagePath, let image = NSImage(contentsOfFile: path) else {
    FileHandle.standardError.write("usage: qpreview-panel <image>\n".data(using: .utf8)!)
    exit(2)
}

/// Transparent images need a matte that contrasts with the artwork, otherwise a
/// white icon on a white card is invisible.
func matte(for image: NSImage) -> NSColor {
    var rect = NSRect(origin: .zero, size: image.size)
    guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
        return .white
    }

    // average the artwork over a 32x32 downsample, ignoring transparent pixels
    let side = 32
    var pixels = [UInt8](repeating: 0, count: side * side * 4)
    var total = 0.0
    var opaque = 0
    pixels.withUnsafeMutableBytes { raw in
        guard
            let ctx = CGContext(
                data: raw.baseAddress,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else { return }
        ctx.interpolationQuality = .low
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        let p = raw.bindMemory(to: UInt8.self)
        for i in stride(from: 0, to: side * side * 4, by: 4) {
            let alpha = Double(p[i + 3]) / 255
            if alpha < 0.5 { continue }
            let r = Double(p[i]) / 255 / alpha
            let g = Double(p[i + 1]) / 255 / alpha
            let b = Double(p[i + 2]) / 255 / alpha
            total += 0.2126 * r + 0.7152 * g + 0.0722 * b
            opaque += 1
        }
    }

    guard opaque > 0 else { return .white }
    return (total / Double(opaque)) > 0.55
        ? NSColor(calibratedWhite: 0.16, alpha: 1)
        : .white
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

guard
    let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) })
        ?? NSScreen.main ?? NSScreen.screens.first
else {
    exit(5)
}

var size = image.size
if size.width <= 0 || size.height <= 0 {
    size = NSSize(width: 256, height: 256)
}
if renderOut == nil {
    // shrink only, so small bitmaps are not blown up into mush
    let limit = min(screen.visibleFrame.width, screen.visibleFrame.height) * 0.45
    let scale = min(1, limit / max(size.width, size.height))
    size = NSSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
}

let inset: CGFloat = 10
let card = NSView(frame: NSRect(origin: .zero, size: size))
card.wantsLayer = true
card.layer?.backgroundColor = matte(for: image).cgColor
card.layer?.cornerRadius = 14
card.layer?.masksToBounds = true

let imageView = NSImageView(frame: card.bounds.insetBy(dx: inset, dy: inset))
imageView.image = image
imageView.imageScaling = .scaleProportionallyUpOrDown
imageView.autoresizingMask = [.width, .height]
card.addSubview(imageView)

if let out = renderOut {
    guard let rep = card.bitmapImageRepForCachingDisplay(in: card.bounds) else { exit(3) }
    card.cacheDisplay(in: card.bounds, to: rep)
    guard let png = rep.representation(using: .png, properties: [:]) else { exit(4) }
    try png.write(to: URL(fileURLWithPath: out))
    exit(0)
}

final class PreviewPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// Exit when the nvim that spawned us goes away, even if it was SIGKILLed and
// never got to kill us itself. Otherwise the panel would linger forever.
let parent = getppid()
let watchdog = DispatchSource.makeTimerSource(queue: .main)
watchdog.schedule(deadline: .now() + 1, repeating: 1)
watchdog.setEventHandler {
    if kill(parent, 0) != 0 { exit(0) }
}
watchdog.resume()

let margin: CGFloat = 24
let frame = NSRect(
    x: screen.visibleFrame.maxX - size.width - margin,
    y: screen.visibleFrame.maxY - size.height - margin,
    width: size.width,
    height: size.height
)

let panel = PreviewPanel(
    contentRect: frame,
    styleMask: [.borderless, .nonactivatingPanel],
    backing: .buffered,
    defer: false
)
panel.level = .floating
panel.isOpaque = false
panel.backgroundColor = .clear
panel.hasShadow = true
panel.ignoresMouseEvents = true
panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
panel.contentView = card
panel.orderFrontRegardless()

app.run()
