import CoreGraphics
import Foundation

/// Reads a picture's colours the same way on every device. Points count from the top left.
struct Pixels {
    let width, height: Int
    private let bytes: [UInt8]

    init(_ image: CGImage) {
        width = image.width; height = image.height
        var b = [UInt8](repeating: 0, count: width * height * 4)
        b.withUnsafeMutableBytes { p in
            let c = CGContext(data: p.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        bytes = b
    }

    func color(_ x: Int, _ y: Int) -> (Int, Int, Int) { let i = (y * width + x) * 4; return (Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2])) }
    func alpha(_ x: Int, _ y: Int) -> CGFloat { CGFloat(bytes[(y * width + x) * 4 + 3]) / 255 }
    func brightness(_ x: Int, _ y: Int) -> CGFloat { let c = color(x, y); return CGFloat(max(c.0, c.1, c.2)) / 255 }
}

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }

/// Writes a line of text with its bottom left at `at`, in PDF coordinates.
func write(_ text: String, at: CGPoint, size: CGFloat, in ctx: CGContext) {
    let s = NSAttributedString(string: text, attributes: [.font: NativeFont.systemFont(ofSize: size)]), box = s.size()
    s.draw(in: ctx, box: CGRect(x: at.x, y: at.y, width: ceil(box.width), height: ceil(box.height)))
}
