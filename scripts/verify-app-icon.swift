import AppKit

// Ask macOS to resolve the bundle icon, rather than just inspecting Info.plist.
guard CommandLine.arguments.count == 3 else {
    fatalError("Usage: swift scripts/verify-app-icon.swift /path/to/App.app output.png")
}
let bundlePath = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL.path
let output = CommandLine.arguments[2]
guard let bundle = Bundle(path: bundlePath),
      let iconName = bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
      FileManager.default.fileExists(atPath: bundlePath + "/Contents/Resources/" + iconName) else {
    fatalError("Bundle icon declaration or resource missing")
}
let image = NSWorkspace.shared.icon(forFile: bundlePath)
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 256, pixelsHigh: 256,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
image.draw(in: NSRect(x: 0, y: 0, width: 256, height: 256),
           from: .zero, operation: .copy, fraction: 1)
NSGraphicsContext.restoreGraphicsState()
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
print("macOS resolved icon for \(bundlePath) -> \(output)")
