// The few things that differ between the Mac and iPhone apps. Everything else in the engine is the same code.
#if os(macOS)
import AppKit

typealias NativeColor = NSColor
typealias NativeFont = NSFont

enum Device {
    static let name = "Mac"
    static let system = "macOS"
}
#else
import UIKit

typealias NativeColor = UIColor
typealias NativeFont = UIFont

enum Device {
    static let name = "iPhone"
    static let system = "iOS"
}
#endif

extension NSAttributedString {
    /// Draws in PDF coordinates, where up is positive. Starts at the top left of `box`.
    func draw(in ctx: CGContext, box: CGRect) {
        #if os(macOS)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        draw(with: box, options: [.usesLineFragmentOrigin])
        NSGraphicsContext.restoreGraphicsState()
        #else
        ctx.saveGState()
        ctx.translateBy(x: box.minX, y: box.maxY)
        ctx.scaleBy(x: 1, y: -1)        // iOS draws text with down as positive
        UIGraphicsPushContext(ctx)
        draw(with: CGRect(origin: .zero, size: box.size), options: [.usesLineFragmentOrigin], context: nil)
        UIGraphicsPopContext()
        ctx.restoreGState()
        #endif
    }
}
