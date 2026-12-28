import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum CompressionChoice: Hashable {
    case high, balanced, small, target(Int)
}

struct CompressionResult {
    let data: Data
    /// False when the size asked for couldn't be reached, and this is the smallest possible.
    let reachedTarget: Bool
    /// The original bytes, because nothing smaller could be made.
    let unchanged: Bool
    /// Sharpness limit used for pictures, or nil if none were changed.
    let dpi: Int?
}

/// Stops work that's no longer wanted, such as when another option is picked.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
    func cancel() { lock.lock(); stopped = true; lock.unlock() }
    func check() throws { if isCancelled { throw CancellationError() } }
}

/// Makes a PDF smaller by shrinking its pictures and packing its structure tightly.
/// Text, links, forms and bookmarks are carried over as they are. Use from one thread at a time.
final class Compressor: @unchecked Sendable {
    private struct Picture {
        let num: Int
        let width, height, bytes: Int
        /// How large it's shown, in points.
        let shown: CGSize
        /// Transparency for another picture. Kept lossless, because blur shows up as halos.
        let isMask: Bool
    }

    let original: Data
    let isSigned: Bool
    private let file: PDFFile
    private var pictures: [Picture] = []
    private let lock = NSLock()

    /// Reads the file, letting PDFKit repair it first if its structure is damaged.
    /// PDFKit isn't safe on several threads, so call this inside `PDFEngine.run`.
    static func open(_ data: Data) throws -> Compressor {
        if let c = try? Compressor(data, reading: data) { return c }
        guard let doc = PDFDocument(data: data), !doc.isEncrypted, let repaired = doc.dataRepresentation() else { throw PDFEngineError.unreadable }
        do { return try Compressor(data, reading: repaired) } catch { throw PDFEngineError.unreadable }
    }

    private init(_ original: Data, reading data: Data) throws {
        self.original = original
        file = try PDFFile(data)
        guard !file.isEncrypted else { throw PDFFileError.encrypted }
        isSigned = !file.signatureFields().signed.isEmpty
        let writer = PDFRewriter(file)
        _ = try writer.write()          // proves every part can be read
        findPictures(in: writer.reached, sizes: PictureSizes.measure(data, file))
    }

    private func findPictures(in nums: [Int], sizes: PictureSizes) {
        var masks: [Int: CGSize] = [:], skip: Set<Int> = []
        var found: [(num: Int, d: [String: PDFObj], bytes: Int, shown: CGSize)] = []
        for num in nums {
            guard case .stream(let d, _) = file.object(num), file.resolve(d["Subtype"]).name == "Image" else { continue }
            let shown = sizes.shown[num] ?? sizes.largestPage
            if case .ref(let m, _)? = d["SMask"] {
                // Colours already blended with their mask must keep matching it, pixel for pixel.
                if file.resolve(d["SMask"]).dict?["Matte"] != nil { skip.formUnion([num, m]) }
                let old = masks[m] ?? .zero
                masks[m] = CGSize(width: max(old.width, shown.width), height: max(old.height, shown.height))
            }
            found.append((num, d, file.resolve(d["Length"]).int ?? 0, shown))
        }
        for f in found where !skip.contains(f.num) && f.bytes > 2048 {
            guard let w = file.resolve(f.d["Width"]).int, let h = file.resolve(f.d["Height"]).int, w > 0, h > 0,
                  w < 60_000, h < 60_000, file.resolve(f.d["ImageMask"]) != .bool(true),
                  file.resolve(f.d["Mask"]).array == nil,           // one colour marks see-through areas
                  (file.resolve(f.d["SMaskInData"]).int ?? 0) == 0 else { continue }
            pictures.append(Picture(num: f.num, width: w, height: h, bytes: f.bytes,
                                    shown: masks[f.num] ?? f.shown, isMask: masks[f.num] != nil))
        }
    }

    // MARK: Compressing

    private struct Level {
        let dpi: Double, quality: Double
        /// 0 keeps the most detail, 1 the least.
        init(_ t: Double) { dpi = 300 * pow(40.0 / 300, t); quality = 0.85 - 0.65 * t }
        init(dpi: Double, quality: Double) { self.dpi = dpi; self.quality = quality }
    }

    func compress(_ choice: CompressionChoice, cancel: CancelFlag = CancelFlag()) throws -> CompressionResult {
        switch choice {
        case .high: return finish(try write(Level(dpi: 220, quality: 0.8), cancel), dpi: 220)
        case .balanced: return finish(try write(Level(dpi: 150, quality: 0.6), cancel), dpi: 150)
        case .small: return finish(try write(Level(dpi: 96, quality: 0.4), cancel), dpi: 96)
        case .target(let size):
            if original.count <= size { return CompressionResult(data: original, reachedTarget: true, unchanged: true, dpi: nil) }
            let tidied = try PDFRewriter(file).write()
            if tidied.count <= size { return finish(tidied, dpi: nil) }
            // Look for the most detail that still fits.
            var low = 0.0, high = 1.0, best: (data: Data, level: Level)?
            for _ in 0..<7 {
                let middle = (low + high) / 2, level = Level(middle), data = try write(level, cancel)
                if data.count <= size {
                    best = (data, level)
                    high = middle
                    if Double(data.count) > Double(size) * 0.94 { break }
                } else { low = middle }
            }
            if let best { return finish(best.data, dpi: Int(best.level.dpi)) }
            let level = Level(1), data = try write(level, cancel)
            return finish(data, dpi: Int(level.dpi), reachedTarget: data.count <= size)
        }
    }

    private func finish(_ data: Data, dpi: Int?, reachedTarget: Bool = true) -> CompressionResult {
        data.count < original.count
            ? CompressionResult(data: data, reachedTarget: reachedTarget, unchanged: false, dpi: pictures.isEmpty ? nil : dpi)
            : CompressionResult(data: original, reachedTarget: reachedTarget, unchanged: true, dpi: nil)
    }

    private func write(_ level: Level, _ cancel: CancelFlag) throws -> Data {
        var smaller: [Int: PDFRewriter.Stream] = [:]
        let results = NSLock(), work = OperationQueue()
        // Each picture can need a lot of memory, so only do a few at once.
        work.maxConcurrentOperationCount = min(4, ProcessInfo.processInfo.activeProcessorCount)
        for p in pictures {
            work.addOperation { [self] in
                autoreleasepool {
                    guard !cancel.isCancelled, let s = shrink(p, level) else { return }
                    results.lock(); smaller[p.num] = s; results.unlock()
                }
            }
        }
        work.waitUntilAllOperationsAreFinished()
        try cancel.check()
        return try PDFRewriter(file, replacing: smaller).write()
    }

    /// Returns nil when the picture is better left alone.
    private func shrink(_ p: Picture, _ level: Level) -> PDFRewriter.Stream? {
        var scale = max(Double(p.shown.width) / 72 * level.dpi / Double(p.width), Double(p.shown.height) / 72 * level.dpi / Double(p.height))
        if scale > 0.9 { scale = 1 }    // too little to gain for the blur
        if p.isMask && scale == 1 { return nil }
        let w = max(1, Int((Double(p.width) * scale).rounded())), h = max(1, Int((Double(p.height) * scale).rounded()))
        guard w * h <= 120_000_000, let page = pageShowing(p, width: w, height: h) else { return nil }

        var d: [String: PDFObj] = [:]
        lock.lock()
        if let old = file.object(p.num).dict {
            for k in ["Type", "Subtype", "SMask", "Mask", "Intent", "Interpolate", "StructParent", "OC", "Name"] { d[k] = old[k] }
        }
        lock.unlock()
        d["Width"] = .int(w); d["Height"] = .int(h); d["BitsPerComponent"] = .int(8)

        let data: Data
        if p.isMask {
            guard let ctx = Self.canvas(w, h, gray: CGColorSpaceCreateDeviceGray()) else { return nil }
            Self.draw(page, in: ctx)
            guard let packed = Zlib.deflate(Self.rows(ctx, w, h)) else { return nil }
            data = packed
            d["ColorSpace"] = .name("DeviceGray"); d["Filter"] = .name("FlateDecode")
        } else {
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            Self.draw(page, in: ctx)
            let gray = Self.isGray(ctx)
            guard let color = ctx.makeImage() else { return nil }
            var image = color
            if gray {
                guard let g = Self.canvas(w, h, gray: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!) else { return nil }
                g.draw(color, in: CGRect(x: 0, y: 0, width: w, height: h))
                guard let i = g.makeImage() else { return nil }
                image = i
            }
            guard let jpeg = Self.jpeg(image, quality: level.quality, gray: gray) else { return nil }
            data = jpeg
            d["ColorSpace"] = .name(gray ? "DeviceGray" : "DeviceRGB"); d["Filter"] = .name("DCTDecode")
        }
        return Double(data.count) < Double(p.bytes) * 0.95 ? PDFRewriter.Stream(dict: d, data: data) : nil
    }

    /// A one-page PDF holding only this picture. Letting macOS draw it handles every way a PDF can store one.
    private func pageShowing(_ p: Picture, width: Int, height: Int) -> CGPDFPage? {
        lock.lock()
        defer { lock.unlock() }
        guard case .stream(let old, let start) = file.object(p.num), let bytes = try? file.contents(old, start) else { return nil }
        let keep = ["Type", "Subtype", "Width", "Height", "ColorSpace", "BitsPerComponent", "Decode", "Filter", "DecodeParms", "Intent"]
        let n = file.nextNumber
        let box = PDFObj.array([.int(0), .int(0), .int(width), .int(height)])
        let streams: [Int: PDFRewriter.Stream] = [
            p.num: .init(dict: old.filter { keep.contains($0.key) }, data: Data(bytes)),
            n: .init(dict: [:], data: Data("\(width) 0 0 \(height) 0 0 cm /I Do".utf8))]
        let page: [String: PDFObj] = ["Type": .name("Page"), "Parent": .ref(n + 2, 0), "MediaBox": box, "Contents": .ref(n, 0),
                                      "Resources": .dict(["XObject": .dict(["I": .ref(p.num, 0)])])]
        let added: [Int: PDFObj] = [n + 1: .dict(page),
                                    n + 2: .dict(["Type": .name("Pages"), "Kids": .array([.ref(n + 1, 0)]), "Count": .int(1)]),
                                    n + 3: .dict(["Type": .name("Catalog"), "Pages": .ref(n + 2, 0)])]
        guard let data = try? PDFRewriter(file, root: .ref(n + 3, 0), replacing: streams, adding: added).write(),
              let provider = CGDataProvider(data: data as CFData), let doc = CGPDFDocument(provider) else { return nil }
        return doc.page(at: 1)
    }

    // MARK: Pixels

    private static func canvas(_ w: Int, _ h: Int, gray: CGColorSpace) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: gray, bitmapInfo: CGImageAlphaInfo.none.rawValue)
    }

    private static func draw(_ page: CGPDFPage, in ctx: CGContext) {
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
        ctx.interpolationQuality = .high
        ctx.drawPDFPage(page)
    }

    private static func rows(_ ctx: CGContext, _ w: Int, _ h: Int) -> [UInt8] {
        guard let base = ctx.data else { return [] }
        var out: [UInt8] = []
        out.reserveCapacity(w * h)
        for y in 0..<h { out += UnsafeRawBufferPointer(start: base + y * ctx.bytesPerRow, count: w) }
        return out
    }

    private static func isGray(_ ctx: CGContext) -> Bool {
        guard let base = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        let step = max(1, ctx.width * ctx.height / 400_000)     // every pixel of small pictures, a sample of big ones
        var i = 0
        while i < ctx.width * ctx.height {
            let p = base + (i / ctx.width) * ctx.bytesPerRow + (i % ctx.width) * 4
            if abs(Int(p[0]) - Int(p[1])) > 3 || abs(Int(p[1]) - Int(p[2])) > 3 { return false }
            i += step
        }
        return true
    }

    private static func jpeg(_ image: CGImage, quality: Double, gray: Bool) -> Data? {
        let out = NSMutableData()
        // The PDF names the colours itself, so leave out the profile, which would add 3 KB to every picture.
        guard let plain = image.copy(colorSpace: gray ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB()),
              let dst = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, plain, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dst) ? out as Data : nil
    }

    // MARK: Checking

    /// What must be the same afterwards. Call inside `PDFEngine.run`.
    static func fingerprint(_ data: Data) throws -> [String] {
        let doc = try PDFEngine.open(data)
        return (0..<doc.pageCount).map { i in
            guard let p = doc.page(at: i) else { return "" }
            return "\(p.bounds(for: .cropBox)) \(p.rotation) \(p.annotations.count) \(p.string ?? "")"
        }
    }
}

// MARK: - How large pictures are shown

/// Follows each page's drawing instructions to see how large its pictures appear.
private final class PictureSizes {
    var shown: [Int: CGSize] = [:]
    var largestPage = CGSize(width: 612, height: 792)

    private let file: PDFFile
    private let table = CGPDFOperatorTableCreate()!
    private var ctm = CGAffineTransform.identity
    private var saved: [CGAffineTransform] = []
    private var resources: [[String: PDFObj]] = []
    private var contents: [CGPDFContentStreamRef] = []
    /// Phone scanners often save one point per pixel, giving pages a metre wide. Count those as A3.
    private var oversize: CGFloat = 1
    private var steps = 0       // files are untrusted, so nothing may run away

    static func measure(_ data: Data, _ file: PDFFile) -> PictureSizes {
        let m = PictureSizes(file)
        m.run(data)
        return m
    }

    private init(_ file: PDFFile) {
        self.file = file
        CGPDFOperatorTableSetCallback(table, "q") { _, info in
            let m = Unmanaged<PictureSizes>.fromOpaque(info!).takeUnretainedValue()
            if m.saved.count < 1000 { m.saved.append(m.ctm) }
        }
        CGPDFOperatorTableSetCallback(table, "Q") { _, info in
            let m = Unmanaged<PictureSizes>.fromOpaque(info!).takeUnretainedValue()
            if let last = m.saved.popLast() { m.ctm = last }
        }
        CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
            let m = Unmanaged<PictureSizes>.fromOpaque(info!).takeUnretainedValue()
            var v = [CGFloat](repeating: 0, count: 6)
            for i in (0..<6).reversed() { guard CGPDFScannerPopNumber(scanner, &v[i]) else { return } }
            m.ctm = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5]).concatenating(m.ctm)
        }
        CGPDFOperatorTableSetCallback(table, "Do") { scanner, info in
            var name: UnsafePointer<CChar>?
            guard CGPDFScannerPopName(scanner, &name), let name else { return }
            Unmanaged<PictureSizes>.fromOpaque(info!).takeUnretainedValue().show(name)
        }
    }

    deinit { CGPDFOperatorTableRelease(table) }

    private func run(_ data: Data) {
        guard let provider = CGDataProvider(data: data as CFData), let doc = CGPDFDocument(provider) else { return }
        let pages = file.pages(limit: 20_000)
        var largest = CGSize.zero
        for i in 0..<min(doc.numberOfPages, 20_000) {
            guard let page = doc.page(at: i + 1) else { continue }
            let box = page.getBoxRect(.cropBox).size
            if box.width * box.height > largest.width * largest.height { largest = box }
            guard pages.count == doc.numberOfPages else { continue }
            oversize = min(1, 1191 / max(box.width, box.height, 1))
            // For a damaged page this returns null, although it's declared never to.
            let made: CGPDFContentStreamRef? = CGPDFContentStreamCreateWithPage(page)
            guard let content = made else { continue }
            follow(content, pages[i])
            CGPDFContentStreamRelease(content)
        }
        if largest.width > 0, largest.height > 0 { largestPage = largest }
    }

    private func follow(_ content: CGPDFContentStreamRef, _ names: [String: PDFObj]) {
        let made: CGPDFScannerRef? = CGPDFScannerCreate(content, table, Unmanaged.passUnretained(self).toOpaque())
        guard let scanner = made else { return }
        let before = (ctm, saved)
        if contents.isEmpty { ctm = .identity }
        saved = []
        resources.append(names)
        contents.append(content)
        CGPDFScannerScan(scanner)
        CGPDFScannerRelease(scanner)
        contents.removeLast()
        resources.removeLast()
        (ctm, saved) = before
    }

    private func show(_ name: UnsafePointer<CChar>) {
        steps += 1
        guard steps < 200_000, contents.count < 12, let content = contents.last, let names = resources.last,
              case .ref(let num, _)? = file.resolve(names["XObject"]).dict?[String(cString: name)],
              let d = file.object(num).dict else { return }
        switch file.resolve(d["Subtype"]).name {
        case "Image":
            var w = hypot(ctm.a, ctm.b), h = hypot(ctm.c, ctm.d)
            guard w.isFinite, h.isFinite else { return }
            // Real posters hold more detail than this, and keep it.
            if let pixels = file.resolve(d["Width"]).int, Double(pixels) <= Double(w) / 72 * 100 { w *= oversize; h *= oversize }
            let old = shown[num] ?? .zero
            shown[num] = CGSize(width: max(old.width, w), height: max(old.height, h))
        case "Form":
            var stream: CGPDFStreamRef?, inner: CGPDFDictionaryRef?
            guard let object = CGPDFContentStreamGetResource(content, "XObject", name),
                  CGPDFObjectGetValue(object, .stream, &stream), let stream,
                  let dict = CGPDFStreamGetDictionary(stream),
                  CGPDFDictionaryGetDictionary(dict, "Resources", &inner), let inner else { return }
            let outer = ctm
            let m = (file.resolve(d["Matrix"]).array ?? []).compactMap { file.resolve($0).number }.map { CGFloat($0) }
            if m.count == 6 { ctm = CGAffineTransform(a: m[0], b: m[1], c: m[2], d: m[3], tx: m[4], ty: m[5]).concatenating(ctm) }
            let made: CGPDFContentStreamRef? = CGPDFContentStreamCreateWithStream(stream, inner, content)
            if let form = made {
                follow(form, file.resolve(d["Resources"]).dict ?? [:])
                CGPDFContentStreamRelease(form)
            }
            ctm = outer
        default: return
        }
    }
}

// MARK: - Writing

/// Writes a fresh, tightly packed copy of a PDF: only the parts still in use, without old versions.
final class PDFRewriter {
    struct Stream { var dict: [String: PDFObj]; var data: Data }

    private let file: PDFFile
    private let root: PDFObj
    private let info: PDFObj?
    private let streams: [Int: Stream]
    private let added: [Int: PDFObj]
    private var numbers: [Int: Int] = [:]
    /// Every object used, by its number in the original file.
    private(set) var reached: [Int] = []

    init(_ file: PDFFile, root: PDFObj? = nil, replacing streams: [Int: Stream] = [:], adding added: [Int: PDFObj] = [:]) {
        self.file = file
        self.root = root ?? file.trailer["Root"] ?? .null
        info = root == nil ? file.trailer["Info"] : nil
        self.streams = streams
        self.added = added
    }

    func write() throws -> Data {
        numbers = [:]
        reached = []
        var trailer: [String: PDFObj] = ["Type": .name("XRef"), "Root": renumber(root)]
        guard case .ref? = trailer["Root"] else { throw PDFFileError.damaged }
        if let info, case .ref = renumber(info) { trailer["Info"] = renumber(info) }
        if let id = file.resolve(file.trailer["ID"]).array?.first, let first = file.resolve(id).string {
            trailer["ID"] = .array([.string(first), .string((0..<16).map { _ in .random(in: 0...255) })])
        }

        var out = Data("%PDF-\(version)\n%".utf8) + Data([0xE2, 0xE3, 0xCF, 0xD3, 10])
        var places: [Int: (kind: UInt8, a: Int, b: Int)] = [:]
        var waiting: [(num: Int, text: String)] = [], packs: [[(num: Int, text: String)]] = []
        func put(_ num: Int, _ dict: [String: PDFObj], _ data: Data) {
            var d = dict
            d["Length"] = .int(data.count)
            places[num] = (1, out.count, 0)
            out += Data("\(num) 0 obj\n\(PDFObj.dict(d).written)\nstream\n".utf8) + data + Data("\nendstream\nendobj\n".utf8)
        }

        var i = 0
        while i < reached.count {       // grows as objects lead to others
            let old = reached[i], num = i + 1
            i += 1
            if let s = streams[old] {
                let (d, data) = packed(s.dict, s.data)
                put(num, renumber(d), data)
                continue
            }
            switch added[old] ?? file.object(old) {
            case .stream(let d, let start):
                let (d, data) = packed(cleaned(d), Data(try file.contents(d, start)))
                put(num, renumber(d), data)
            case .null:
                guard !file.isBroken(old) else { throw PDFFileError.damaged }
                waiting.append((num, "null"))
            case .dict(let d): waiting.append((num, PDFObj.dict(renumber(cleaned(d))).written))
            case let other: waiting.append((num, renumber(other).written))
            }
            if waiting.count == 200 { packs.append(waiting); waiting = [] }
        }
        if !waiting.isEmpty { packs.append(waiting) }

        var next = reached.count + 1
        for pack in packs {
            var head = "", body = ""
            for (i, o) in pack.enumerated() {
                head += "\(o.num) \(body.utf8.count) "
                body += o.text + "\n"
                places[o.num] = (2, next, i)
            }
            let (d, data) = packed(["Type": .name("ObjStm"), "N": .int(pack.count), "First": .int(head.utf8.count)], Data((head + body).utf8))
            put(next, d, data)
            next += 1
        }

        let start = out.count
        places[next] = (1, start, 0)
        var table = Data([0, 0, 0, 0, 0, 0, 255, 255])
        for n in 1...next {
            guard let p = places[n] else { throw PDFFileError.damaged }
            table.append(p.kind)
            for shift in [32, 24, 16, 8, 0] { table.append(UInt8(p.a >> shift & 255)) }
            table.append(UInt8(p.b >> 8 & 255))
            table.append(UInt8(p.b & 255))
        }
        trailer["Size"] = .int(next + 1)
        trailer["W"] = .array([.int(1), .int(5), .int(2)])
        let (d, data) = packed(trailer, table)
        put(next, d, data)
        out += Data("startxref\n\(start)\n%%EOF\n".utf8)
        return out
    }

    private var version: String {
        let own = String(decoding: file.bytes.dropFirst(5).prefix(3), as: UTF8.self)
        return ["1.6", "1.7", "2.0"].contains(own) ? own : "1.5"
    }

    private func packed(_ dict: [String: PDFObj], _ data: Data) -> ([String: PDFObj], Data) {
        guard file.resolve(dict["Filter"]) == .null, dict["F"] == nil, data.count > 64,
              let small = Zlib.deflate([UInt8](data)), small.count < data.count else { return (dict, data) }
        var d = dict
        d["Filter"] = .name("FlateDecode")
        d["DecodeParms"] = nil
        return (d, small)
    }

    /// Leaves out other apps' private data, page thumbnails, and signatures, which no longer hold
    /// once anything in the file changes.
    private func cleaned(_ dict: [String: PDFObj]) -> [String: PDFObj] {
        var d = dict
        d["PieceInfo"] = nil
        d["SigFlags"] = nil
        if d["Type"]?.name == "Page" { d["Thumb"] = nil }
        if d["Type"]?.name == "Catalog" { d["Perms"] = nil; d["DSS"] = nil }
        if let v = d["V"], file.resolve(v).dict?["ByteRange"] != nil { d["V"] = nil }
        if let form = d["AcroForm"]?.dict { d["AcroForm"] = .dict(form.filter { $0.key != "SigFlags" }) }
        return d
    }

    private func renumber(_ d: [String: PDFObj]) -> [String: PDFObj] { d.mapValues(renumber) }

    private func renumber(_ o: PDFObj) -> PDFObj {
        switch o {
        case .array(let a): return .array(a.map(renumber))
        case .dict(let d): return .dict(renumber(d))
        case .ref(let n, _):
            if let new = numbers[n] { return .ref(new, 0) }
            guard streams[n] != nil || added[n] != nil || file.exists(n) else { return .null }
            reached.append(n)
            numbers[n] = reached.count
            return .ref(reached.count, 0)
        default: return o
        }
    }
}

/// The wrapper PDF puts around Apple's compression.
enum Zlib {
    static func deflate(_ data: [UInt8]) -> Data? {
        guard !data.isEmpty, let body = try? (Data(data) as NSData).compressed(using: .zlib) else { return nil }
        var a: UInt32 = 1, b: UInt32 = 0
        data.withUnsafeBufferPointer { p in
            var i = 0
            while i < p.count {
                let end = min(i + 5552, p.count)    // the most that can't overflow
                while i < end { a &+= UInt32(p[i]); b &+= a; i += 1 }
                a %= 65521; b %= 65521
            }
        }
        let sum = b << 16 | a
        return Data([0x78, 0x9C]) + (body as Data) + Data([24, 16, 8, 0].map { UInt8(sum >> $0 & 255) })
    }
}
