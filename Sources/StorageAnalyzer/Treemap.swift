import SwiftUI

struct TreemapCell {
    let node: FileNode
    let rect: CGRect
}

/// Squarified treemap layout (Bruls, Huizing, van Wijk).
enum TreemapLayout {
    /// Returns leaf cells (for drawing / hit testing) and a rect for every placed node (for highlighting).
    static func layout(_ root: FileNode, in rect: CGRect) -> ([TreemapCell], [ObjectIdentifier: CGRect]) {
        var out: [TreemapCell] = []
        var rects: [ObjectIdentifier: CGRect] = [:]
        place(root, rect, &out, &rects)
        return (out, rects)
    }

    private static func place(_ node: FileNode, _ rect: CGRect, _ out: inout [TreemapCell],
                              _ rects: inout [ObjectIdentifier: CGRect]) {
        guard rect.width >= 0.5, rect.height >= 0.5 else { return }
        rects[node.id] = rect
        let kids = node.children.filter { $0.size > 0 }
        if !node.isDirectory || kids.isEmpty || rect.width < 2 || rect.height < 2 {
            out.append(TreemapCell(node: node, rect: rect))
            return
        }
        let total = Double(kids.reduce(0) { $0 + $1.size })
        let scale = Double(rect.width * rect.height) / total
        var remaining = rect
        var i = 0
        while i < kids.count {
            let side = Double(min(remaining.width, remaining.height))
            var rowArea = 0.0
            var worst = Double.infinity
            var j = i
            let maxA = Double(kids[i].size) * scale   // sorted descending → first is largest
            while j < kids.count {
                let a = Double(kids[j].size) * scale
                let s = rowArea + a
                let w = max((side * side * maxA) / (s * s), (s * s) / (side * side * a))
                if j > i && w > worst { break }
                rowArea = s; worst = w; j += 1
            }
            let thickness = CGFloat(rowArea / max(side, 0.0001))
            if remaining.width >= remaining.height {
                let t = min(thickness, remaining.width)
                var y = remaining.minY
                for k in i..<j {
                    let h = CGFloat(Double(kids[k].size) * scale) / max(t, 0.0001)
                    place(kids[k], CGRect(x: remaining.minX, y: y, width: t, height: h), &out, &rects)
                    y += h
                }
                remaining = CGRect(x: remaining.minX + t, y: remaining.minY,
                                   width: remaining.width - t, height: remaining.height)
            } else {
                let t = min(thickness, remaining.height)
                var x = remaining.minX
                for k in i..<j {
                    let w = CGFloat(Double(kids[k].size) * scale) / max(t, 0.0001)
                    place(kids[k], CGRect(x: x, y: remaining.minY, width: w, height: t), &out, &rects)
                    x += w
                }
                remaining = CGRect(x: remaining.minX, y: remaining.minY + t,
                                   width: remaining.width, height: remaining.height - t)
            }
            i = j
        }
    }
}


enum TreemapRenderer {
    /// Draws all cells once into a bitmap with cushion-style gradients.
    static func render(_ cells: [TreemapCell], size: CGSize, scale: CGFloat,
                       colorMap: [String: Int]) -> CGImage? {
        let w = Int(size.width * scale), h = Int(size.height * scale)
        guard w > 0, h > 0, let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))

        let space = CGColorSpaceCreateDeviceRGB()
        let flat = Palette.rgb.map { CGColor(red: $0.0, green: $0.1, blue: $0.2, alpha: 1) }
        let gradients: [CGGradient] = Palette.rgb.map { (r, g, b) in
            let hi = (r + (1 - r) * 0.35, g + (1 - g) * 0.35, b + (1 - b) * 0.35)
            let lo = (r * 0.55, g * 0.55, b * 0.55)
            let comps: [CGFloat] = [hi.0, hi.1, hi.2, 1, r, g, b, 1, lo.0, lo.1, lo.2, 1]
            return CGGradient(colorSpace: space, colorComponents: comps, locations: [0, 0.5, 1], count: 3)!
        }
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.25))
        ctx.setLineWidth(0.5)
        for c in cells {
            let i = Palette.index(for: c.node, map: colorMap)
            let r = c.rect
            if r.width > 3 && r.height > 3 {
                ctx.saveGState()
                ctx.clip(to: r)
                ctx.drawLinearGradient(gradients[i], start: r.origin,
                                       end: CGPoint(x: r.maxX, y: r.maxY), options: [])
                ctx.restoreGState()
                ctx.stroke(r)
            } else {
                ctx.setFillColor(flat[i])
                ctx.fill(r)
            }
        }
        return ctx.makeImage()
    }
}

/// Hover info lives in its own object so mouse movement only refreshes the status bar.
@MainActor
final class HoverModel: ObservableObject {
    @Published private(set) var node: FileNode?
    func set(_ n: FileNode?) { if n !== node { node = n } }
}

@MainActor
final class TreemapState: ObservableObject {
    @Published private(set) var image: CGImage?
    @Published private(set) var imageScale: CGFloat = 2
    private(set) var cells: [TreemapCell] = []
    private(set) var rects: [ObjectIdentifier: CGRect] = [:]
    private var key = ""
    private var task: Task<Void, Never>?

    func update(root: FileNode, size: CGSize, generation: Int, scale: CGFloat, colorMap: [String: Int]) {
        let k = "\(Int(size.width))x\(Int(size.height))-\(generation)-\(root.id.hashValue)-\(scale)"
        guard k != key, size.width > 0, size.height > 0 else { return }
        let firstLayout = key.isEmpty
        key = k
        task?.cancel()
        task = Task {
            if !firstLayout { try? await Task.sleep(for: .milliseconds(120)) } // debounce resizes
            if Task.isCancelled { return }
            let result = await Task.detached(priority: .userInitiated) { () -> ([TreemapCell], [ObjectIdentifier: CGRect], CGImage?) in
                let (cells, rects) = TreemapLayout.layout(root, in: CGRect(origin: .zero, size: size))
                let img = TreemapRenderer.render(cells, size: size, scale: scale, colorMap: colorMap)
                return (cells, rects, img)
            }.value
            if Task.isCancelled { return }
            cells = result.0
            rects = result.1
            imageScale = scale
            image = result.2
        }
    }

    func cell(at pt: CGPoint) -> TreemapCell? {
        // Cells are in layout order; a linear scan with cheap rect checks is fast enough for clicks/hover.
        for c in cells where c.rect.contains(pt) { return c }
        return nil
    }
}

struct TreemapView: View {
    @EnvironmentObject var model: AppModel
    let root: FileNode
    let hover: HoverModel   // intentionally not observed
    @StateObject private var state = TreemapState()
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                if let img = state.image {
                    Image(decorative: img, scale: state.imageScale)
                        .resizable()
                        .frame(width: geo.size.width, height: geo.size.height)
                }
                SelectionOverlay(rect: model.selected.flatMap { state.rects[$0.id] })
            }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { pt in
                if let c = state.cell(at: pt) { model.select(c.node, reveal: true) }
            }
            .onContinuousHover { phase in
                if case .active(let pt) = phase { hover.set(state.cell(at: pt)?.node) } else { hover.set(nil) }
            }
            .contextMenu { TreemapMenu(hover: hover) }
            .onAppear { refresh(geo.size) }
            .onChange(of: geo.size) { _, s in refresh(s) }
            .onChange(of: model.generation) { _, _ in refresh(geo.size) }
            .onChange(of: root.id) { _, _ in refresh(geo.size) }
        }
        .background(Color.black)
    }

    private func refresh(_ size: CGSize) {
        state.update(root: root, size: size, generation: model.generation,
                     scale: displayScale, colorMap: model.colorMap)
    }
}

private struct SelectionOverlay: View {
    let rect: CGRect?
    var body: some View {
        if let r = rect {
            ZStack {
                Rectangle().stroke(Color.white, lineWidth: 2)
                Rectangle().stroke(Color.black, lineWidth: 1).padding(2)
            }
            .frame(width: max(r.width, 4), height: max(r.height, 4))
            .offset(x: r.minX, y: r.minY)
            .allowsHitTesting(false)
        }
    }
}

/// Menu actions resolve the hovered node at click time, so building the menu never depends on hover state.
private struct TreemapMenu: View {
    @EnvironmentObject var model: AppModel
    let hover: HoverModel
    private var target: FileNode? { hover.node ?? model.selected }
    var body: some View {
        Button("Reveal in Finder") { if let n = target { model.revealInFinder(n) } }
        Button("Open") { if let n = target { model.open(n) } }
        Button("Copy Path") { if let n = target { model.copyPath(n) } }
        Button("Select") { if let n = target { model.select(n, reveal: true) } }
        Divider()
        Button("Move to Trash…", role: .destructive) { if let n = target { model.trash(n) } }
    }
}
