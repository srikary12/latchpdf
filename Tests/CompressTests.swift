import AppKit
import PDFKit

/// A made-up photo: soft shapes with some grain, so it compresses like a real one.
func picture(_ w: Int, _ h: Int, gray: Bool = false, alpha: Bool = false, cmyk: Bool = false) -> CGImage {
    let space = cmyk ? CGColorSpaceCreateDeviceCMYK() : gray ? CGColorSpaceCreateDeviceGray() : CGColorSpace(name: CGColorSpace.sRGB)!
    let info: CGImageAlphaInfo = cmyk || gray ? .none : alpha ? .premultipliedLast : .noneSkipLast
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info.rawValue)!
    let W = CGFloat(w), H = CGFloat(h)
    if !alpha { c.setFillColor(gray ? NSColor(white: 0.9, alpha: 1).cgColor : NSColor(srgbRed: 0.55, green: 0.75, blue: 0.9, alpha: 1).cgColor); c.fill(CGRect(x: 0, y: 0, width: w, height: h)) }
    c.setFillColor(gray ? NSColor(white: 0.2, alpha: 1).cgColor : NSColor(srgbRed: 0.8, green: 0.25, blue: 0.15, alpha: 1).cgColor)
    c.fillEllipse(in: CGRect(x: W * 0.1, y: H * 0.2, width: W * 0.4, height: H * 0.6))
    c.setFillColor(gray ? NSColor(white: 0.5, alpha: 1).cgColor : NSColor(srgbRed: 0.15, green: 0.5, blue: 0.2, alpha: 1).cgColor)
    c.fill(CGRect(x: W * 0.55, y: H * 0.1, width: W * 0.35, height: H * 0.5))
    var seed: UInt32 = 7
    let p = c.data!.assumingMemoryBound(to: UInt8.self), n = cmyk || !gray ? 4 : 1
    for y in 0..<h { for x in 0..<w {
        let q = p + y * c.bytesPerRow + x * n
        if alpha && q[3] < 255 { continue }
        seed = seed &* 1664525 &+ 1013904223
        let grain = Int(seed >> 28) - 8
        for k in 0..<min(n, 3) { q[k] = UInt8(max(0, min(255, Int(q[k]) + grain))) }
    } }
    return c.makeImage()!
}

func asJPEG(_ i: CGImage) -> CGImage {
    let d = NSMutableData(), dst = CGImageDestinationCreateWithData(d, "public.jpeg" as CFString, 1, nil)!
    CGImageDestinationAddImage(dst, i, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary); CGImageDestinationFinalize(dst)
    return CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(d, nil)!, 0, nil)!
}

/// A page of text with a picture in the given place.
func pdf(_ pages: [(CGImage, CGRect)]) -> Data {
    let d = NSMutableData(); var r = CGRect(x: 0, y: 0, width: 612, height: 792)
    let c = CGContext(consumer: CGDataConsumer(data: d)!, mediaBox: &r, nil)!
    for (i, p) in pages.enumerated() {
        c.beginPDFPage(nil)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        ("Page number \(i + 1)" as NSString).draw(at: CGPoint(x: 60, y: 740), withAttributes: [.font: NSFont.systemFont(ofSize: 20)])
        c.setFillColor(NSColor(srgbRed: 0.95, green: 0.9, blue: 0.6, alpha: 1).cgColor); c.fill(p.1.insetBy(dx: -10, dy: -10))
        c.draw(p.0, in: p.1)
        c.endPDFPage()
    }
    c.closePDF()
    return d as Data
}

/// Average brightness and colour difference between two files' first pages, 0 to 255.
func drift(_ a: Data, _ b: Data) -> Double {
    func pixels(_ d: Data) -> [UInt8] {
        let doc = CGPDFDocument(CGDataProvider(data: d as CFData)!)!
        let c = CGContext(data: nil, width: 306, height: 396, bitsPerComponent: 8, bytesPerRow: 306 * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.setFillColor(.white); c.fill(CGRect(x: 0, y: 0, width: 306, height: 396)); c.scaleBy(x: 0.5, y: 0.5); c.interpolationQuality = .high
        c.drawPDFPage(doc.page(at: 1)!)
        return Array(UnsafeRawBufferPointer(start: c.data!, count: 306 * 396 * 4))
    }
    return zip(pixels(a), pixels(b)).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(306 * 396 * 3)
}

func runCompressTests(_ out: URL, rich: Data, signed: Data) throws {
    print("Compressing")
    let full = CGRect(x: 60, y: 200, width: 480, height: 360)
    func size(_ d: Data) -> String { "\(d.count / 1000) KB" }
    func same(_ a: Data, _ b: Data) -> Bool { (try? Compressor.fingerprint(a)) == (try? Compressor.fingerprint(b)) }

    let kinds: [(String, CGImage)] = [("photo", asJPEG(picture(2400, 1800))), ("uncompressed picture", picture(1600, 1200)), ("gray scan", asJPEG(picture(2000, 1500, gray: true))),
                                      ("print colours (CMYK)", picture(1200, 900, cmyk: true)), ("see-through picture", picture(1600, 1200, alpha: true))]
    for (name, image) in kinds {
        let before = pdf([(image, full)]), r = try Compressor.open(before).compress(.balanced)
        check("\(name): much smaller", r.data.count < before.count / 3 && !r.unchanged, "\(size(before)) to \(size(r.data))")
        check("\(name): looks the same, text kept", drift(before, r.data) < 2.5 && same(before, r.data), "\(drift(before, r.data))")
        try r.data.write(to: out.appendingPathComponent("compressed-\(name.prefix(5)).pdf"))
    }

    let photo = pdf((0..<3).map { _ in (asJPEG(picture(2400, 1800)), full) }), c = try Compressor.open(photo)
    let sizes = try [CompressionChoice.high, .balanced, .small].map { try c.compress($0).data.count }
    check("options get smaller in order", photo.count > sizes[0] && sizes[0] > sizes[1] && sizes[1] > sizes[2], "\(photo.count) \(sizes)")
    for part in [0.5, 0.1, 0.04] {
        let want = Int(Double(photo.count) * part), r = try c.compress(.target(want))
        check("target \(want / 1000) KB: fits without wasting room", r.reachedTarget && r.data.count <= want && Double(r.data.count) > Double(want) * 0.6 && same(photo, r.data), "\(r.data.count) of \(want)")
    }
    let tiny = try c.compress(.target(1000))
    check("impossible target says so and gives the smallest", !tiny.reachedTarget && tiny.data.count < sizes[2] && same(photo, tiny.data), "\(tiny.data.count)")
    let roomy = try c.compress(.target(photo.count + 1))
    check("already small enough: file untouched", roomy.unchanged && roomy.reachedTarget && roomy.data == photo)

    let big = asJPEG(picture(2400, 1800)), small = pdf([(big, CGRect(x: 60, y: 500, width: 80, height: 60))])
    let shrunk = try Compressor.open(small).compress(.high).data
    check("a picture shown small is cut to what's visible", shrunk.count < 40_000, size(shrunk))
    let d2 = NSMutableData(); var huge = CGRect(x: 0, y: 0, width: 2400, height: 1800)
    let hc = CGContext(consumer: CGDataConsumer(data: d2)!, mediaBox: &huge, nil)!; hc.beginPDFPage(nil); hc.draw(big, in: huge); hc.endPDFPage(); hc.closePDF()
    let phone = try Compressor.open(d2 as Data), ph = try [CompressionChoice.high, .balanced, .small].map { try phone.compress($0).data.count }
    check("phone scans with giant pages shrink too", d2.length > ph[0] && ph[1] < d2.length / 2 && ph[2] < d2.length / 10, "\(d2.length) \(ph)")
    let twice = try Compressor.open(c.compress(.small).data).compress(.small)
    check("compressing again never makes it bigger", twice.data.count <= sizes[2])

    let r = try Compressor.open(rich).compress(.small).data, d = PDFDocument(data: r)!
    check("links, form and bookmark kept", target(d, 0) == [2] && d.page(at: 0)!.annotations.contains { $0.widgetStringValue == "Filled" }
          && d.page(at: 0)!.annotations.contains { ($0.action as? PDFActionURL)?.url?.host == "example.com" }
          && d.outlineRoot?.child(at: 0)?.destination?.page.map { d.index(for: $0) } == 2 && same(rich, r))
    check("result opens in Merge & Edit and can be signed", (try? DigitalSigning.sign(r, with: testSigner("Asha"))).map { DigitalVerifier.check($0).first?.integrity == .intact } ?? false)

    let s = try Compressor.open(signed)
    check("notices a digital signature", s.isSigned && !c.isSigned)
    let unsigned = try s.compress(.small)
    if !unsigned.unchanged {
        let left = try Compressor.open(unsigned.data).isSigned
        check("no broken signature left behind", DigitalVerifier.check(unsigned.data).isEmpty && !left)
    }

    let stop = CancelFlag(); stop.cancel()
    do { _ = try c.compress(.balanced, cancel: stop); check("stops when asked", false) } catch { check("stops when asked", error is CancellationError) }
    do { _ = try Compressor.open(Data("hello".utf8)); check("non-PDF rejected", false) } catch { check("non-PDF rejected", true) }
    // Some real files contain objects that just say "null".
    var made = Data("%PDF-1.4\n".utf8), at: [Int] = []
    for (i, o) in ["<</Type/Catalog/Pages 2 0 R/Lang 4 0 R>>", "<</Type/Pages/Kids[3 0 R]/Count 1>>", "<</Type/Page/Parent 2 0 R/MediaBox[0 0 200 200]>>", "null"].enumerated() {
        at.append(made.count); made += Data("\(i + 1) 0 obj\n\(o)\nendobj\n".utf8)
    }
    let table = made.count
    made += Data(("xref\n0 5\n0000000000 65535 f \n" + at.map { String(format: "%010d 00000 n \n", $0) }.joined() + "trailer\n<</Size 5/Root 1 0 R>>\nstartxref\n\(table)\n%%EOF\n").utf8)
    check("empty objects aren't mistaken for damage", (try? Compressor.open(made).compress(.small)).map { PDFDocument(data: $0.data)?.pageCount == 1 } ?? false)
    // Broken files must be repaired or refused, never crash or lose pages.
    var bad = 0, survived = 0
    for i in 0..<300 {
        var b = i % 2 == 0 ? rich : made
        for k in 0...(i % 4) {
            let spot = (i * 7919 + k * 104_729) % b.count
            switch (i + k) % 3 {
            case 0: b[spot] = UInt8((i * 31 + k) % 256)
            case 1: b.removeSubrange(spot..<min(b.count, spot + 1 + i % 25))
            default: b[max(0, b.count - 1 - spot % 600)] = UInt8(32 + i % 90)
            }
        }
        guard let c = try? Compressor.open(b), let r = try? c.compress(.small) else { continue }
        survived += 1
        if let was = PDFDocument(data: b)?.pageCount, PDFDocument(data: r.data)?.pageCount != was { bad += 1 }
    }
    check("many damaged files still open", survived > 50, "\(survived)")
    check("damaged files never lose pages", bad == 0, "\(bad)")
}
