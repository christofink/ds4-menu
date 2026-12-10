// Draws AppIcon.icns from the same DwarfStar Chip as the menu bar icon. Only needed
// again if the icon design in src/Icon.swift changes; from the repository root run:
//
//   swiftc -o /tmp/make-app-icon appicon/main.swift src/Icon.swift && /tmp/make-app-icon
import AppKit

let icon = makeDwarfStarChipStatusIcon()

/// Draws `image` (black on clear) into `rect` in a single colour.
func draw(_ image: NSImage, in rect: NSRect, color: NSColor) {
    let context = NSGraphicsContext.current!.cgContext
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    image.draw(in: rect)
    context.setBlendMode(.sourceIn)
    color.setFill()
    context.fill(rect)
    context.endTransparencyLayer()
    context.setBlendMode(.normal)
}

/// One icon at `pixels` square, laid out on Apple's 1024-point grid: an
/// 824-point rounded square with a margin around it.
func render(pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let context = NSGraphicsContext.current!.cgContext
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)

    // Night-sky tile.
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                            xRadius: 185, yRadius: 185)
    NSGradient(starting: NSColor(red: 0.16, green: 0.19, blue: 0.36, alpha: 1),
               ending: NSColor(red: 0.04, green: 0.05, blue: 0.11, alpha: 1))!
        .draw(in: tile, angle: -90)

    // The Finder icon uses the running appearance.
    let scale: CGFloat = 25
    let chip = NSRect(x: 512 - icon.chip.size.width * scale / 2,
                      y: 512 - icon.chip.size.height * scale / 2,
                      width: icon.chip.size.width * scale,
                      height: icon.chip.size.height * scale)
    draw(icon.chip, in: chip, color: .white)
    let emblem = NSRect(x: chip.minX + icon.emblemRect.minX * scale,
                        y: chip.minY + icon.emblemRect.minY * scale,
                        width: icon.emblemRect.width * scale,
                        height: icon.emblemRect.height * scale)
    draw(icon.emblem, in: emblem, color: .systemGreen)

    return bitmap.representation(using: .png, properties: [:])!
}

let iconset = URL(fileURLWithPath: "build/AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    try! render(pixels: points).write(to: iconset.appendingPathComponent("icon_\(points)x\(points).png"))
    try! render(pixels: points * 2).write(to: iconset.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", "-o", "AppIcon.icns", iconset.path]
try! iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { exit(iconutil.terminationStatus) }
print("Wrote AppIcon.icns")
