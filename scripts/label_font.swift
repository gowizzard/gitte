import CoreGraphics
import CoreText
import Foundation

let width = 24
let height = 48
let advance: CGFloat = 18
let baseline = 33
let first: UInt8 = 33
let last: UInt8 = 126

let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    FileHandle.standardError.write("usage: swift scripts/label_font.swift FONT_NAME OUTPUT\n".data(using: .utf8)!)
    exit(1)
}
let probe = CTFontCreateWithName(arguments[1] as CFString, 100, nil)
var glyph = CTFontGetGlyphWithName(probe, "M" as CFString)
var measured = CGSize.zero
CTFontGetAdvancesForGlyphs(probe, .horizontal, &glyph, &measured, 1)
let font = CTFontCreateWithName(arguments[1] as CFString, 100 * advance / measured.width, nil)

var output = Data()
for code in first...last {
    var pixels = [UInt8](repeating: 0, count: width * height)
    let context = CGContext(
        data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    context.setShouldAntialias(true)
    context.setAllowsFontSmoothing(false)
    let text = NSAttributedString(
        string: String(UnicodeScalar(code)),
        attributes: [
            kCTFontAttributeName as NSAttributedString.Key: font,
            kCTForegroundColorAttributeName as NSAttributedString.Key: CGColor(gray: 1, alpha: 1),
        ])
    context.textPosition = CGPoint(x: (CGFloat(width) - advance) / 2, y: CGFloat(height - baseline))
    CTLineDraw(CTLineCreateWithAttributedString(text), context)
    output.append(contentsOf: pixels)
}
try output.write(to: URL(fileURLWithPath: arguments[2]))
