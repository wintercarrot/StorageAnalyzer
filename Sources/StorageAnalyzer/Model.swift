import Foundation
import SwiftUI
import AppKit

final class FileNode: Identifiable, Hashable {
    let name: String
    let isDirectory: Bool
    /// Only set on the scan root; other nodes derive their path from parents.
    var rootPath: String?
    var size: Int64
    var fileCount: Int
    var children: [FileNode] = []
    weak var parent: FileNode?

    init(name: String, isDirectory: Bool, size: Int64 = 0, fileCount: Int = 0) {
        self.name = name
        self.isDirectory = isDirectory
        self.size = size
        self.fileCount = fileCount
    }

    var id: ObjectIdentifier { ObjectIdentifier(self) }
    static func == (a: FileNode, b: FileNode) -> Bool { a === b }
    func hash(into h: inout Hasher) { h.combine(id) }

    var path: String {
        if let rootPath { return rootPath }
        guard let parent else { return name }
        let p = parent.path
        return p.hasSuffix("/") ? p + name : p + "/" + name
    }
    var url: URL { URL(fileURLWithPath: path, isDirectory: isDirectory) }

    var ext: String {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex,
              name.index(after: dot) != name.endIndex else { return "(none)" }
        return name[name.index(after: dot)...].lowercased()
    }

    var ancestors: [FileNode] {
        var out: [FileNode] = []
        var p = parent
        while let n = p { out.append(n); p = n.parent }
        return out
    }
}

struct ExtensionStat: Identifiable {
    let ext: String
    let bytes: Int64
    let count: Int
    let color: Color
    var id: String { ext }
}

/// Thread-safe progress counter shared with the background scanner.
final class ScanProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var _files = 0
    private var _bytes: Int64 = 0
    private var _cancelled = false
    var files: Int { lock.withLock { _files } }
    var bytes: Int64 { lock.withLock { _bytes } }
    var cancelled: Bool { lock.withLock { _cancelled } }
    func add(files: Int, bytes: Int64) { lock.withLock { _files += files; _bytes += bytes } }
    func cancel() { lock.withLock { _cancelled = true } }
}

enum Scanner {
    static let keys: [URLResourceKey] = [
        .isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey,
        .fileAllocatedSizeKey, .volumeIdentifierKey, .isRegularFileKey,
    ]

    static func scan(_ root: URL, progress: ScanProgress) -> FileNode {
        let volume = (try? root.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        let node = FileNode(name: root.path == "/" ? "/" : root.lastPathComponent, isDirectory: true)
        node.rootPath = root.path
        scanDir(node, url: root, volume: volume, progress: progress)
        return node
    }

    private static let keySet = Set(keys)

    private static func scanDir(_ dir: FileNode, url dirURL: URL, volume: NSObject?, progress: ScanProgress) {
        if progress.cancelled { return }
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: dirURL, includingPropertiesForKeys: keys, options: []) else { return }

        var localFiles = 0
        var localBytes: Int64 = 0
        var kids: [FileNode] = []
        kids.reserveCapacity(items.count)

        for url in items {
            guard let v = try? url.resourceValues(forKeys: keySet) else { continue }
            if v.isSymbolicLink == true { continue }
            if v.isDirectory == true {
                // Don't cross into other volumes (avoids double counting /System/Volumes/Data etc.)
                if let volume, let vid = v.volumeIdentifier as? NSObject, !vid.isEqual(volume) { continue }
                let child = FileNode(name: url.lastPathComponent, isDirectory: true)
                child.parent = dir
                scanDir(child, url: url, volume: volume, progress: progress)
                kids.append(child)
            } else {
                let s = Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
                let child = FileNode(name: url.lastPathComponent, isDirectory: false, size: s, fileCount: 1)
                child.parent = dir
                kids.append(child)
                localFiles += 1
                localBytes += s
            }
        }
        progress.add(files: localFiles, bytes: localBytes)
        kids.sort { $0.size > $1.size }
        dir.children = kids
        dir.size = kids.reduce(0) { $0 + $1.size }
        dir.fileCount = kids.reduce(0) { $0 + $1.fileCount }
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var root: FileNode?
    @Published var selected: FileNode?
    private(set) var expanded: Set<ObjectIdentifier> = []
    @Published var isScanning = false
    @Published var scannedFiles = 0
    @Published var scannedBytes: Int64 = 0
    @Published var extensionStats: [ExtensionStat] = []
    @Published var generation = 0   // bumped whenever the tree changes
    @Published var errorMessage: String?

    private(set) var colorMap: [String: Int] = [:]
    /// Flattened visible rows of the tree (only expanded directories contribute children).
    @Published private(set) var rows: [TreeRowItem] = []
    private var rowIndex: [ObjectIdentifier: FileNode] = [:]
    private var progress: ScanProgress?
    private var timer: Timer?

    func colorIndex(for node: FileNode) -> Int { Palette.index(for: node, map: colorMap) }
    func color(for node: FileNode) -> Color { Palette.colors[colorIndex(for: node)] }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Analyze"
        if panel.runModal() == .OK, let url = panel.url { scan(url) }
    }

    func scan(_ url: URL) {
        cancel()
        let p = ScanProgress()
        progress = p
        isScanning = true
        root = nil
        selected = nil
        expanded = []
        rows = []
        rowIndex = [:]
        scannedFiles = 0
        scannedBytes = 0
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let p = self.progress else { return }
                self.scannedFiles = p.files
                self.scannedBytes = p.bytes
            }
        }
        Task.detached(priority: .userInitiated) {
            let result = Scanner.scan(url, progress: p)
            await MainActor.run {
                guard self.progress === p else { return }
                self.timer?.invalidate()
                self.isScanning = false
                if p.cancelled { return }
                self.scannedFiles = p.files
                self.scannedBytes = p.bytes
                self.root = result
                self.expanded = [result.id]
                self.recomputeStats()
                self.rebuildRows()
            }
        }
    }

    func cancel() {
        progress?.cancel()
        timer?.invalidate()
        isScanning = false
    }

    func rescan() { if let r = root { scan(r.url) } }

    func recomputeStats() {
        guard let root else { extensionStats = []; return }
        var bytes: [String: Int64] = [:]
        var counts: [String: Int] = [:]
        var stack = [root]
        while let n = stack.popLast() {
            if n.isDirectory { stack.append(contentsOf: n.children) }
            else { bytes[n.ext, default: 0] += n.size; counts[n.ext, default: 0] += 1 }
        }
        let sorted = bytes.sorted { $0.value > $1.value }
        var map: [String: Int] = [:]
        for (i, kv) in sorted.prefix(Palette.extCount).enumerated() { map[kv.key] = i }
        colorMap = map
        extensionStats = sorted.map {
            ExtensionStat(ext: $0.key, bytes: $0.value, count: counts[$0.key] ?? 0,
                          color: Palette.colors[map[$0.key] ?? Palette.other])
        }
        generation += 1
    }

    func select(_ node: FileNode?, reveal: Bool = false) {
        guard selected !== node else { return }
        selected = node
        if reveal, let node {
            let missing = node.ancestors.filter { !expanded.contains($0.id) }
            if !missing.isEmpty {
                for a in missing { expanded.insert(a.id) }
                rebuildRows()
            }
        }
    }

    func selectID(_ id: ObjectIdentifier?) { select(id.flatMap { rowIndex[$0] }) }

    func toggle(_ node: FileNode) {
        if expanded.contains(node.id) { expanded.remove(node.id) } else { expanded.insert(node.id) }
        rebuildRows()
    }

    func rebuildRows() {
        guard let root else { rows = []; rowIndex = [:]; return }
        var out: [TreeRowItem] = []
        var index: [ObjectIdentifier: FileNode] = [:]
        func walk(_ n: FileNode, _ depth: Int) {
            let open = expanded.contains(n.id)
            out.append(TreeRowItem(node: n, depth: depth, isExpanded: open))
            index[n.id] = n
            if open { for c in n.children { walk(c, depth + 1) } }
        }
        walk(root, 0)
        rows = out
        rowIndex = index
    }

    func revealInFinder(_ node: FileNode) {
        NSWorkspace.shared.activateFileViewerSelecting([node.url])
    }

    func open(_ node: FileNode) { NSWorkspace.shared.open(node.url) }

    func copyPath(_ node: FileNode) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(node.url.path, forType: .string)
    }

    func trash(_ node: FileNode) {
        guard let parent = node.parent else { return }
        let alert = NSAlert()
        alert.messageText = "Move “\(node.name)” to the Trash?"
        alert.informativeText = "\(formatBytes(node.size)) will be freed once the Trash is emptied."
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try FileManager.default.trashItem(at: node.url, resultingItemURL: nil)
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        parent.children.removeAll { $0 === node }
        var p: FileNode? = parent
        while let n = p {
            n.size -= node.size
            n.fileCount -= node.fileCount
            n.children.sort { $0.size > $1.size }
            p = n.parent
        }
        if selected === node { selected = parent }
        recomputeStats()
        rebuildRows()
    }
}

func formatBytes(_ b: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: b, countStyle: .file)
}

struct TreeRowItem: Identifiable {
    let node: FileNode
    let depth: Int
    let isExpanded: Bool
    var id: ObjectIdentifier { node.id }
}

enum Palette {
    static let rgb: [(CGFloat, CGFloat, CGFloat)] = [
        (0.25, 0.47, 0.85), (0.90, 0.33, 0.30), (0.30, 0.72, 0.40), (0.95, 0.70, 0.20),
        (0.62, 0.40, 0.85), (0.20, 0.75, 0.80), (0.92, 0.50, 0.75), (0.65, 0.55, 0.35),
        (0.55, 0.80, 0.25), (0.95, 0.55, 0.20), (0.40, 0.55, 0.65), (0.80, 0.80, 0.35),
        (0.60, 0.60, 0.60),  // other
        (0.45, 0.45, 0.45),  // directory
    ]
    static let extCount = 12
    static let other = 12
    static let directory = 13
    static let colors: [Color] = rgb.map { Color(red: $0.0, green: $0.1, blue: $0.2) }

    static func index(for node: FileNode, map: [String: Int]) -> Int {
        node.isDirectory ? directory : (map[node.ext] ?? other)
    }
}
