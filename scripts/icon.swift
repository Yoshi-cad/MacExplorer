// アプリアイコンを描画して iconset を書き出す: swift icon.swift <出力.iconset>
import AppKit
let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
func draw(_ px: Int) -> Data {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
    func c(_ h: Int) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
    func rr(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ q: CGFloat) -> NSBezierPath { NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: q, yRadius: q) }
    NSGradient(starting: c(0xF4F8FC), ending: c(0xCFE0F1))!.draw(in: rr(100, 100, 824, 824, 185), angle: -90)
    c(0xD9962B).setFill(); rr(232, 560, 270, 170, 36).fill()
    NSGradient(starting: c(0xF0B23C), ending: c(0xE09D2C))!.draw(in: rr(232, 300, 560, 372, 36), angle: -90)
    c(0xFFFFFF).setFill(); rr(276, 420, 472, 214, 18).fill()
    NSGradient(starting: c(0xFFDD78), ending: c(0xF9BF45))!.draw(in: rr(232, 284, 560, 300, 36), angle: -90)
    c(0x2F7FD6).setFill(); rr(392, 284, 240, 128, 30).fill()
    c(0xF9BF45).setFill(); rr(448, 284, 128, 64, 14).fill()
    NSGraphicsContext.restoreGraphicsState()
    return r.representation(using: .png, properties: [:])!
}
for s in [16, 32, 128, 256, 512] {
    try draw(s).write(to: out.appendingPathComponent("icon_\(s)x\(s).png"))
    try draw(s * 2).write(to: out.appendingPathComponent("icon_\(s)x\(s)@2x.png"))
}
