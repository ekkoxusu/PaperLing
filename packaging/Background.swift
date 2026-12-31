import AppKit

let size = NSSize(width: 620, height: 370)
for scale in [1, 2] {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 620*scale, pixelsHigh: 370*scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    bitmap.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let cream = NSColor(red: 1, green: 0.98, blue: 0.95, alpha: 1)
    let peach = NSColor(red: 1, green: 0.88, blue: 0.78, alpha: 1)
    let orange = NSColor(red: 0.91, green: 0.31, blue: 0.10, alpha: 1)
    NSGradient(starting: cream, ending: peach)!.draw(in: NSRect(origin: .zero, size: size), angle: -75)
    func label(_ text: NSString, _ y: CGFloat, _ point: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) {
        let attr: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: point, weight: weight), .foregroundColor: color]
        text.draw(at: NSPoint(x:(620-text.size(withAttributes:attr).width)/2, y:y), withAttributes:attr)
    }
    label("安装纸译 PaperLing", 294, 26, .bold, NSColor(white:0.16,alpha:1))
    label("将左侧的纸译拖到右侧的「应用程序」文件夹", 257, 16, .regular, NSColor(white:0.33,alpha:1))
    let arrow = NSBezierPath()
    arrow.lineWidth = 6
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.move(to:NSPoint(x:268,y:158))
    arrow.line(to:NSPoint(x:352,y:158))
    arrow.move(to:NSPoint(x:335,y:175))
    arrow.line(to:NSPoint(x:352,y:158))
    arrow.line(to:NSPoint(x:335,y:141))
    orange.setStroke()
    arrow.stroke()
    label("安装完成后，从「应用程序」打开纸译，按 ⌥ Space 唤起。", 27, 13, .regular, NSColor(white:0.34,alpha:1))
    NSGraphicsContext.restoreGraphicsState()
    let path = CommandLine.arguments[1] + (scale == 1 ? "/guide.png" : "/guide@2x.png")
    try bitmap.representation(using:.png,properties:[:])!.write(to: URL(fileURLWithPath:path))
}
