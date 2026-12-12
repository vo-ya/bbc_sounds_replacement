import AppKit

// Draw at each target resolution so the smallest waveform stays legible.
func chunk(_ type: String, _ bytes: Data) -> Data {
    var length = UInt32(bytes.count + 8).bigEndian
    return Data(type.utf8) + withUnsafeBytes(of: &length) { Data($0) } + bytes
}
func color(_ rgb: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(rgb >> 16)/255, green: CGFloat(rgb >> 8 & 255)/255,
            blue: CGFloat(rgb & 255)/255, alpha: alpha)
}

func draw(_ size: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil, pixelsWide:size, pixelsHigh:size,
        bitsPerSample:8, samplesPerPixel:4, hasAlpha:true, isPlanar:false,
        colorSpaceName:.deviceRGB, bytesPerRow:0, bitsPerPixel:0)!
    NSGraphicsContext.saveGraphicsState()
    let graphics = NSGraphicsContext(bitmapImageRep:bitmap)!
    NSGraphicsContext.current = graphics
    let scale = CGFloat(size)/1024
    graphics.cgContext.scaleBy(x:scale,y:scale)
    let tile = NSBezierPath(roundedRect:NSRect(x:100,y:100,width:824,height:824),xRadius:190,yRadius:190)
    let shadow = NSShadow()
    shadow.shadowColor = color(0,0.32)
    shadow.shadowBlurRadius = 27*scale
    shadow.shadowOffset = NSSize(width:0,height:-16*scale)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    color(0x111115).setFill()
    tile.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors:[color(0x101013),color(0x1B1A20),color(0x36353C)])!.draw(in:tile,angle:90)
    color(0xffffff,0.15).setStroke()
    tile.lineWidth = 3
    tile.stroke()
    // The waveform rises to a peak, then trails off in a smaller echo.
    let heights: [CGFloat] = size <= 32 ? [156,390,566,278,168] : [124,296,526,358,206,380,152]
    let spacing: CGFloat = size <= 32 ? 122 : 89
    let width: CGFloat = size <= 32 ? 85 : 63
    let wave = NSBezierPath()
    for (index,height) in heights.enumerated() {
        let x = 512 + CGFloat(index - heights.count/2)*spacing
        wave.append(NSBezierPath(roundedRect:NSRect(x:x-width/2,y:512-height/2,width:width,height:height),
                                 xRadius:width/2,yRadius:width/2))
    }
    NSGraphicsContext.saveGraphicsState()
    shadow.shadowColor = color(0xff4a06,0.24)
    shadow.shadowOffset = .zero
    shadow.shadowBlurRadius = 38*scale
    shadow.set()
    color(0xff6515).setFill()
    wave.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors:[color(0xff3c19),color(0xff6516),color(0xffac38)])!.draw(in:wave, angle:68)
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using:.png,properties:[:])!
}

var icons = Data()
for (type,size) in [("icp4",16),("ic11",32),("icp5",32),("ic12",64),("ic07",128),
                    ("ic13",256),("ic08",256),("ic14",512),("ic09",512),("ic10",1024)] {
    icons.append(chunk(type, draw(size)))
}
try chunk("icns",icons).write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
