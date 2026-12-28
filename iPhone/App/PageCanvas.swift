import SwiftUI
import UIKit

enum PageTool: String, CaseIterable, Identifiable {
    case select, text, sign, draw, highlight, redact, erase
    var id: String { rawValue }
    var title: String { self == .select ? "Move" : rawValue.capitalized }
    var icon: String {
        switch self {
        case .select: return "hand.draw"; case .text: return "textformat"; case .sign: return "signature"; case .draw: return "scribble"
        case .highlight: return "highlighter"; case .redact: return "rectangle.fill"; case .erase: return "eraser"
        }
    }
    var hint: String {
        switch self {
        case .select: return "Tap something you added to change it, or drag it to move it."
        case .text: return "Tap where you want to type."
        case .sign: return "Tap where your signature should go."
        case .draw: return "Draw with one finger. Use two to move around."
        case .highlight: return "Drag across what you want to highlight."
        case .redact: return "Drag to black out an area. What’s underneath is removed when you save."
        case .erase: return "Drag to white out an area, then use Text to type over it."
        }
    }
    /// One finger draws, so moving around the page takes two.
    var drags: Bool { [.draw, .highlight, .redact, .erase].contains(self) }
}

/// One page that can be zoomed and written on. Uses the same drawing code as saving, so what's on screen is what ends up in the file.
struct PageCanvas: UIViewRepresentable {
    let page: PageItem
    let image: CGImage?
    var tool: PageTool = .select
    var color: RGB = .black
    var penWidth: CGFloat = 2
    var fillsWidth = false
    @Binding var selected: UUID?
    var zoomed: (CGFloat) -> Void = { _ in }
    var tapped: (CGPoint) -> Void = { _ in }
    var editText: (Markup) -> Void = { _ in }
    var commit: ([Markup]) -> Void = { _ in }

    func makeUIView(context: Context) -> PageCanvasView { PageCanvasView() }

    func updateUIView(_ v: PageCanvasView, context: Context) {
        v.select = { selected = $0 }
        v.fillsWidth = fillsWidth && context.environment.verticalSizeClass == .compact
        v.zoomed = zoomed; v.tapped = tapped; v.editText = editText; v.commit = commit
        v.show(page, image, tool: tool, color: color, penWidth: penWidth, selected: selected)
    }
}

final class PageCanvasView: UIScrollView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    fileprivate var select: (UUID?) -> Void = { _ in }
    fileprivate var zoomed: (CGFloat) -> Void = { _ in }
    fileprivate var tapped: (CGPoint) -> Void = { _ in }
    fileprivate var editText: (Markup) -> Void = { _ in }
    fileprivate var commit: ([Markup]) -> Void = { _ in }

    private let sheet = UIView()
    private let picture = UIImageView()
    private let ink = MarkupOverlay()
    private let drag = DragRecognizer()
    private var page: PageItem?
    private var tool: PageTool = .select
    private var color: RGB = .black
    private var penWidth: CGFloat = 2
    private var last = CGPoint.zero
    private var start = CGPoint.zero
    fileprivate var fillsWidth = false { didSet { if fillsWidth != oldValue { setNeedsLayout() } } }
    private var resizeAnchor: CGPoint?      // the corner that stays put, in the sheet's coordinates

    init() {
        super.init(frame: .zero)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 6
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        backgroundColor = .secondarySystemBackground
        sheet.backgroundColor = .white
        sheet.layer.shadowOpacity = 0.2; sheet.layer.shadowRadius = 5; sheet.layer.shadowOffset = CGSize(width: 0, height: 1)
        ink.isOpaque = false; ink.backgroundColor = .clear; ink.contentMode = .redraw; ink.isUserInteractionEnabled = false
        addSubview(sheet); sheet.addSubview(picture); sheet.addSubview(ink)
        drag.maximumNumberOfTouches = 1
        drag.delegate = self
        drag.addTarget(self, action: #selector(dragged))
        sheet.addGestureRecognizer(drag)
        panGestureRecognizer.require(toFail: drag)
        sheet.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap)))
        sheet.isAccessibilityElement = true
        sheet.accessibilityTraits = .allowsDirectInteraction
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    fileprivate func show(_ page: PageItem, _ image: CGImage?, tool: PageTool, color: RGB, penWidth: CGFloat, selected: UUID?) {
        let turned = self.page?.id != page.id || self.page?.rotation != page.rotation
        self.page = page; self.tool = tool; self.color = color; self.penWidth = penWidth
        if turned { zoomScale = 1; ink.draft = nil }
        picture.image = image.map { UIImage(cgImage: $0) }
        ink.page = page
        ink.selected = selected
        ink.outlinesErasures = tool != .draw
        panGestureRecognizer.minimumNumberOfTouches = tool.drags ? 2 : 1
        sheet.accessibilityLabel = "Page"
        sheet.accessibilityHint = tool.hint
        ink.setNeedsDisplay()
        if turned { setNeedsLayout() }
    }

    // MARK: Fitting and zooming

    private var laidOut = CGSize.zero

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let page, bounds.width > 0 else { return }
        let s = page.displaySize, across = (bounds.width - 24) / max(s.width, 1), down = (bounds.height - 24) / max(s.height, 1)
        // The whole page, unless the phone is sideways and that would be too small to use.
        let fit = max(0.01, fillsWidth ? across : min(across, down))
        let size = CGSize(width: s.width * fit, height: s.height * fit)
        if abs(size.width - laidOut.width) > 0.5 || abs(size.height - laidOut.height) > 0.5 {
            zoomScale = 1
            laidOut = size
            sheet.transform = .identity
            sheet.frame = CGRect(origin: .zero, size: size)
            picture.frame = sheet.bounds; ink.frame = sheet.bounds
            ink.scale = fit
            contentSize = size
            sharpen()
            centre()
            contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
        }
        centre()
    }

    private func centre() {
        let x = max(12, (bounds.width - sheet.frame.width) / 2), y = max(12, (bounds.height - sheet.frame.height) / 2)
        let inset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        if contentInset != inset { contentInset = inset }
    }

    /// Redraws at the current zoom, within a sensible amount of memory.
    private func sharpen() {
        let side = max(ink.bounds.width, ink.bounds.height, 1), screen = max(traitCollection.displayScale, 1)
        ink.contentScaleFactor = min(screen * zoomScale, max(screen, 3600 / side))
        ink.setNeedsDisplay()
        zoomed(min(3600, side * screen * zoomScale))
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { sheet }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { centre() }
    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) { sharpen() }

    // MARK: Touches

    private func pagePoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, 0), ink.bounds.width), y: min(max(p.y, 0), ink.bounds.height)).applying(ink.pageToView.inverted())
    }

    /// Fingers are less precise than a mouse, so near misses count.
    private func hit(_ p: CGPoint) -> Markup? {
        let slop = 14 / (ink.scale * zoomScale), at = pagePoint(p)
        return page?.markups.last { $0.paintBounds.insetBy(dx: -slop, dy: -slop).contains(at) }
    }

    private var selectedSignature: Markup? { page?.markups.first { $0.id == ink.selected && $0.kind == .signature } }

    private func handle(at p: CGPoint) -> Int? {
        guard let m = selectedSignature else { return nil }
        return ink.corners(m).firstIndex { hypot($0.x - p.x, $0.y - p.y) < 22 / zoomScale }
    }

    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard g === drag else { return super.gestureRecognizerShouldBegin(g) }
        if tool.drags { return true }
        let from = drag.path.first ?? drag.location(in: sheet)
        return handle(at: from) != nil || hit(from) != nil
    }

    @objc private func tap(_ g: UITapGestureRecognizer) {
        let p = g.location(in: sheet), m = hit(p)
        switch tool {
        case .select:
            if let m, m.kind == .text, m.id == ink.selected { editText(m) } else { select(m?.id) }
        case .text:
            if let m, m.kind == .text { editText(m) } else { tapped(pagePoint(p)) }
        case .sign:
            if let m, m.kind == .signature { select(m.id) } else { tapped(pagePoint(p)) }
        case .draw:
            let at = pagePoint(p)
            commit((page?.markups ?? []) + [Markup(kind: .ink, rect: CGRect(origin: at, size: .zero), points: [at], size: penWidth, color: color)])
        case .highlight, .redact, .erase: break
        }
    }

    @objc private func dragged(_ g: UIPanGestureRecognizer) {
        let now = g.location(in: sheet)
        switch g.state {
        case .began:
            let from = drag.path.first ?? now
            start = pagePoint(from); last = start
            if tool.drags {
                let box = CGRect(origin: start, size: .zero)
                switch tool {
                case .draw:
                    ink.draft = Markup(kind: .ink, rect: box, size: penWidth, color: color)
                case .highlight: ink.draft = Markup(kind: .highlight, rect: box, color: .yellow)
                default: ink.draft = Markup(kind: tool == .redact ? .redact : .erase, rect: box)
                }
            } else if let i = handle(at: from), let m = selectedSignature {
                resizeAnchor = ink.corners(m)[(i + 2) % 4]
                ink.draft = m
            } else if let m = hit(from) {
                select(m.id)
                ink.selected = m.id
                ink.draft = m
            }
            follow(now)
        case .changed: follow(now)
        case .ended:
            follow(now)
            if let m = ink.draft, let page {
                if !tool.drags { commit(page.markups.map { $0.id == m.id ? m : $0 }) }
                else if m.kind == .ink || (m.rect.width > 2 && m.rect.height > 2) { commit(page.markups + [m]) }
            }
            finish()
        default: finish()
        }
    }

    private func finish() { ink.draft = nil; resizeAnchor = nil; ink.setNeedsDisplay() }

    private func follow(_ view: CGPoint) {
        guard var m = ink.draft else { return }
        let p = pagePoint(view)
        if let resizeAnchor { m = resized(m, from: resizeAnchor, to: view) }
        else if !tool.drags { m.move(dx: p.x - last.x, dy: p.y - last.y); last = p }
        else if tool == .draw {
            // The whole path, so it includes what was drawn before iOS decided this was a drag.
            m.points = drag.path.map(pagePoint)
            m.rect = m.points.reduce(CGRect(origin: start, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
        }
        else { m.rect = CGRect(x: min(start.x, p.x), y: min(start.y, p.y), width: abs(p.x - start.x), height: abs(p.y - start.y)) }
        ink.draft = m
        ink.setNeedsDisplay()
    }

    /// Keeps the signature's proportions while following the finger.
    private func resized(_ m: Markup, from anchor: CGPoint, to p: CGPoint) -> Markup {
        let r = m.rect.applying(ink.pageToView), aspect = r.width / max(r.height, 0.01)
        let w = max(abs(p.x - anchor.x), abs(p.y - anchor.y) * aspect, 16 * ink.scale), h = w / aspect
        var m = m
        m.rect = CGRect(x: p.x < anchor.x ? anchor.x - w : anchor.x, y: p.y < anchor.y ? anchor.y - h : anchor.y,
                        width: w, height: h).applying(ink.pageToView.inverted())
        return m
    }
}

/// Every point a finger has passed through, including those between screen updates, so quick strokes stay smooth.
struct FingerPath {
    private(set) var points: [CGPoint] = []
    private weak var finger: UITouch?

    mutating func begin(_ touch: UITouch, in view: UIView?) { finger = touch; points = [touch.location(in: view)] }
    mutating func follow(_ touches: Set<UITouch>, _ event: UIEvent, in view: UIView?) {
        guard let finger, touches.contains(finger) else { return }
        points += (event.coalescedTouches(for: finger) ?? [finger]).map { $0.location(in: view) }
    }
}

/// Remembers where the finger has been since it touched down. iOS only reports a drag once the finger has moved a
/// little, and a redaction has to cover exactly what the person dragged across.
private final class DragRecognizer: UIPanGestureRecognizer {
    private var finger = FingerPath()
    var path: [CGPoint] { finger.points }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if numberOfTouches == 0, let t = touches.first { finger.begin(t, in: view) }
        super.touchesBegan(touches, with: event)
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        finger.follow(touches, event, in: view)
        super.touchesMoved(touches, with: event)
    }
    override func reset() { super.reset(); finger = FingerPath() }
}

/// Everything that's been added to the page, drawn over its picture.
private final class MarkupOverlay: UIView {
    var page: PageItem?
    var draft: Markup?
    var selected: UUID?
    var scale: CGFloat = 1
    var outlinesErasures = true

    /// PDF pages count up from the bottom, and iOS counts down from the top.
    var pageToView: CGAffineTransform {
        (page?.pageToDisplay ?? .identity).concatenating(CGAffineTransform(a: scale, b: 0, c: 0, d: -scale, tx: 0, ty: bounds.height))
    }

    /// Opposite corners are two apart.
    func corners(_ m: Markup) -> [CGPoint] {
        let r = m.rect.applying(pageToView)
        return [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
    }

    override func draw(_ rect: CGRect) {
        guard let page, let ctx = UIGraphicsGetCurrentContext() else { return }
        var shown = page.markups.filter { $0.id != draft?.id }
        if let draft { shown.append(draft) }
        ctx.saveGState()
        ctx.concatenate(pageToView)
        Markup.drawAll(shown, in: ctx)
        ctx.restoreGState()
        for m in shown where m.id == selected || (m.kind == .erase && outlinesErasures) {
            let chosen = m.id == selected
            ctx.setStrokeColor((chosen ? tintColor : UIColor.lightGray).cgColor)
            ctx.setLineWidth(chosen ? 1.5 : 0.5)
            ctx.stroke(m.paintBounds.applying(pageToView).insetBy(dx: -1, dy: -1))
            if chosen && m.kind == .signature {
                for c in corners(m) {
                    let dot = CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)
                    ctx.setFillColor(UIColor.white.cgColor); ctx.fillEllipse(in: dot); ctx.strokeEllipse(in: dot)
                }
            }
        }
    }
}

/// A canvas that keeps its page picture sharp as it's zoomed.
struct LivePage: View {
    let page: PageItem
    var tool: PageTool = .select
    var color: RGB = .black
    var penWidth: CGFloat = 2
    var fillsWidth = false
    @Binding var selected: UUID?
    var tapped: (CGPoint) -> Void = { _ in }
    var editText: (Markup) -> Void = { _ in }
    var commit: ([Markup]) -> Void = { _ in }
    @State private var image: CGImage?
    @State private var pixels: CGFloat = 1200

    private struct Key: Hashable { let id: UUID; let rotation: Int; let pixels: Int }

    var body: some View {
        PageCanvas(page: page, image: image, tool: tool, color: color, penWidth: penWidth, fillsWidth: fillsWidth, selected: $selected,
                   zoomed: { p in let p = max(1200, (p / 400).rounded(.up) * 400); if p != pixels { DispatchQueue.main.async { pixels = p } } },
                   tapped: tapped, editText: editText, commit: commit)
            .task(id: Key(id: page.id, rotation: page.rotation, pixels: Int(pixels))) {
                let page = page, pixels = pixels
                let new = try? await PDFEngine.run { PDFEngine.render(page, maxSide: pixels, includeMarkups: false) }
                if !Task.isCancelled, let new { image = new }
            }
            .onChange(of: page.id) { image = nil; selected = nil }
    }
}
