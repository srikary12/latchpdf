import Foundation

/// The file open in the Sign tab.
struct SigningFile: Identifiable {
    let id = UUID()
    let name: String
    let url: URL?
    var pages: [PageItem]
    var index = 0
    var unsaved = false
    var arrivedUnsaved = false
    var undo: [[PageItem]] = []
    var redo: [[PageItem]] = []

    mutating func show(_ new: [PageItem]) {
        // Turn to the page that changed, so undo never happens out of sight.
        if let i = new.indices.first(where: { new[$0].markups != pages[$0].markups }) { index = i }
        pages = new
        unsaved = arrivedUnsaved || pages.untouchedData == nil
    }
}

/// The file open in the Compress tab.
struct CompressFile: Identifiable {
    let id = UUID()
    let name: String
    let url: URL?
    let data: Data
    let pages: [PageItem]
    let compressor: Compressor
    /// What the compressed copy must still contain.
    let fingerprint: [String]
    var unsaved: Bool
}

/// What's picked in the Compress tab. Kept between files, for doing several the same way.
struct CompressSettings: Equatable {
    enum Mode: Hashable, CaseIterable { case high, balanced, small, size }
    enum Unit: Int, CaseIterable { case kb = 1000, mb = 1_000_000 }

    var mode = Mode.balanced
    var number = ""
    var unit = Unit.mb

    /// The typed size in bytes, or nil if it isn't a size.
    var target: Int? {
        guard let n = Double(number.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")),
              n > 0, n < 1_000_000 else { return nil }
        return max(1, Int(n * Double(unit.rawValue)))
    }

    var choice: CompressionChoice? {
        switch mode { case .high: return .high; case .balanced: return .balanced; case .small: return .small; case .size: return target.map { .target($0) } }
    }

    mutating func fill(_ bytes: Int) {
        unit = bytes >= 1_000_000 ? .mb : .kb
        let n = Double(bytes) / Double(unit.rawValue)
        number = n == n.rounded() ? String(Int(n)) : String(format: "%.1f", n)
    }
}

struct CompressedFile {
    let choice: CompressionChoice
    let result: CompressionResult
    let pages: [PageItem]
}

/// The file open in the Verify tab.
struct CheckedFile {
    let name: String
    let url: URL?
    let data: Data
    var reports: [SignatureReport] = []
    var problem: String?

    /// The same file with its signatures checked.
    func checked(known: [String: String], mine: Set<String>, companions: [String: String]) -> CheckedFile {
        var f = self
        do {
            let pdf = try PDFFile(data)
            if pdf.isEncrypted {
                f.problem = "This PDF is password-protected, so its signatures can’t be checked here. You can unlock a copy, but unlocking removes any signatures."
            } else { f.reports = DigitalVerifier.check(pdf, known: known, mine: mine, companions: companions) }
        } catch { f.problem = "This file’s structure couldn’t be read reliably, so any signatures in it can’t be checked." }
        return f
    }
}

// MARK: Placing things on a page

extension PageItem {
    /// A signature centred on a point in display space, kept inside the page.
    func placing(_ signature: SignatureImage, at d: CGPoint) -> Markup {
        // About the size of a pen signature, but never larger than a third of a small page.
        // 160 points on an ordinary page. Scans can have far bigger pages, where that would be tiny.
        var w = min(max(160, displaySize.width * 0.26), displaySize.width / 3), h = w / signature.aspect
        let tallest = max(70, displaySize.width * 0.11)
        if h > tallest { h = tallest; w = h * signature.aspect }
        let x = min(max(d.x - w / 2, 0), displaySize.width - w), y = min(max(d.y - h / 2, 0), displaySize.height - h)
        return Markup(kind: .signature, rect: CGRect(x: x, y: y, width: w, height: h).applying(pageToDisplay.inverted()),
                      rotation: rotation, signature: signature)
    }

    /// Text whose first line is centred on a point in display space.
    func placing(_ text: String, size: CGFloat, color: RGB, at d: CGPoint) -> Markup {
        let line = Markup.textSize("", size: size)
        return typed(text, size: size, color: color, from: CGPoint(x: d.x, y: d.y + line.height / 2), into: Markup(kind: .text, rect: .zero))
    }

    /// The same text box with new contents. Its top left corner stays put.
    func retyped(_ m: Markup, _ text: String, size: CGFloat, color: RGB) -> Markup {
        let old = m.rect.applying(pageToDisplay)
        return typed(text, size: size, color: color, from: CGPoint(x: old.minX, y: old.maxY), into: m)
    }

    private func typed(_ text: String, size: CGFloat, color: RGB, from topLeft: CGPoint, into m: Markup) -> Markup {
        var m = m
        let s = Markup.textSize(text, size: size)
        m.text = text; m.size = size; m.color = color; m.rotation = rotation
        m.rect = CGRect(x: topLeft.x, y: topLeft.y - s.height, width: s.width, height: s.height).applying(pageToDisplay.inverted())
        return m
    }
}
