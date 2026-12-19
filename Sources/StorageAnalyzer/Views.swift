import SwiftUI
import AppKit
import UniformTypeIdentifiers

@main
struct StorageAnalyzerApp: App {
    @StateObject private var model = AppModel()
    @StateObject private var hover = HoverModel()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        DispatchQueue.main.async { NSApplication.shared.activate(ignoringOtherApps: true) }
    }

    var body: some Scene {
        WindowGroup("Storage Analyzer") {
            ContentView(hover: hover)
                .environmentObject(model)
                .environmentObject(hover)
                .frame(minWidth: 900, minHeight: 600)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Folder…") { model.chooseFolder() }.keyboardShortcut("o")
                Button("Rescan") { model.rescan() }.keyboardShortcut("r").disabled(model.root == nil)
            }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    let hover: HoverModel

    var body: some View {
        Group {
            if model.isScanning {
                ScanningView()
            } else if let root = model.root {
                VSplitView {
                    HSplitView {
                        TreeListView(root: root).frame(minWidth: 450)
                        ExtensionListView().frame(minWidth: 220, idealWidth: 280)
                    }
                    .frame(minHeight: 200)
                    TreemapView(root: root, hover: hover).frame(minHeight: 200)
                }
            } else {
                WelcomeView()
            }
        }
        .safeAreaInset(edge: .bottom) { StatusBar() }
        .toolbar {
            ToolbarItemGroup {
                Button { model.chooseFolder() } label: { Label("Open", systemImage: "folder") }
                Button { model.rescan() } label: { Label("Rescan", systemImage: "arrow.clockwise") }
                    .disabled(model.root == nil || model.isScanning)
                if let sel = model.selected {
                    Button { model.revealInFinder(sel) } label: { Label("Reveal", systemImage: "magnifyingglass") }
                    Button { model.trash(sel) } label: { Label("Trash", systemImage: "trash") }
                        .disabled(sel.parent == nil)
                }
            }
        }
        .alert("Error", isPresented: Binding(get: { model.errorMessage != nil },
                                             set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") {}
        } message: { Text(model.errorMessage ?? "") }
    }
}

struct WelcomeView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "chart.pie.fill").font(.system(size: 56)).foregroundStyle(.tint)
            Text("Storage Analyzer").font(.largeTitle.bold())
            Text("Pick a folder or disk to see what's using space.").foregroundStyle(.secondary)
            HStack {
                Button("Choose Folder…") { model.chooseFolder() }.buttonStyle(.borderedProminent)
                Button("Home") { model.scan(FileManager.default.homeDirectoryForCurrentUser) }
                Button("Macintosh HD") { model.scan(URL(fileURLWithPath: "/")) }
            }
            .controlSize(.large)
            Text("Tip: grant Full Disk Access in System Settings › Privacy & Security for complete results.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ScanningView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
            Text("Scanning…").font(.title2)
            Text("\(model.scannedFiles.formatted()) files · \(formatBytes(model.scannedBytes))")
                .monospacedDigit().foregroundStyle(.secondary)
            Button("Cancel") { model.cancel() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct StatusBar: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var hover: HoverModel
    var body: some View {
        HStack {
            if let sel = hover.node ?? model.selected {
                Text(sel.path).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(formatBytes(sel.size)).monospacedDigit()
            } else if let root = model.root {
                Text(root.path)
                Spacer()
                Text("\(root.fileCount.formatted()) files · \(formatBytes(root.size))").monospacedDigit()
            } else {
                Spacer()
            }
        }
        .font(.callout)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(.bar)
    }
}

// MARK: - Directory tree

struct TreeListView: View {
    @EnvironmentObject var model: AppModel
    let root: FileNode

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                HStack {
                    Text("Name").frame(maxWidth: .infinity, alignment: .leading)
                    Text("% of Parent").frame(width: 130, alignment: .leading)
                    Text("Size").frame(width: 80, alignment: .trailing)
                    Text("Files").frame(width: 70, alignment: .trailing)
                }
                .font(.caption.bold()).foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.vertical, 4)
                Divider()
                List(model.rows, selection: Binding(get: { model.selected?.id },
                                                    set: { model.selectID($0) })) { row in
                    NodeRow(node: row.node, depth: row.depth, isExpanded: row.isExpanded,
                            colorIndex: model.colorIndex(for: row.node), generation: model.generation,
                            toggle: { [weak model] in model?.toggle(row.node) })
                        .equatable()
                }
                .listStyle(.inset)
            }
            .onChange(of: model.selected) { _, sel in
                if let sel { proxy.scrollTo(sel.id) }
            }
        }
    }
}

/// Icons are looked up once per file type instead of once per row.
@MainActor
enum IconCache {
    private static var cache: [String: Image] = [:]
    static func icon(for node: FileNode) -> Image {
        let key = node.isDirectory ? "/dir" : node.ext
        if let i = cache[key] { return i }
        let type: UTType = node.isDirectory ? .folder : (UTType(filenameExtension: node.ext) ?? .data)
        let ns = NSWorkspace.shared.icon(for: type)
        ns.size = NSSize(width: 16, height: 16)
        let img = Image(nsImage: ns)
        cache[key] = img
        return img
    }
}

struct NodeRow: View, Equatable {
    let node: FileNode
    let depth: Int
    let isExpanded: Bool
    let colorIndex: Int
    let generation: Int
    let toggle: () -> Void

    static func == (a: NodeRow, b: NodeRow) -> Bool {
        a.node === b.node && a.depth == b.depth && a.isExpanded == b.isExpanded
            && a.colorIndex == b.colorIndex && a.generation == b.generation
    }

    var body: some View {
        let fraction = node.parent.map { $0.size > 0 ? Double(node.size) / Double($0.size) : 0 } ?? 1
        HStack(spacing: 6) {
            HStack(spacing: 2) {
                if node.isDirectory && !node.children.isEmpty {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption2.bold()).foregroundStyle(.secondary)
                        .frame(width: 12, height: 16)
                        .contentShape(Rectangle())
                        .onTapGesture(perform: toggle)
                } else {
                    Color.clear.frame(width: 12, height: 16)
                }
                IconCache.icon(for: node).frame(width: 16, height: 16)
            }
            .padding(.leading, CGFloat(depth) * 14)
            Text(node.name).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 4) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2).fill(.quaternary)
                    RoundedRectangle(cornerRadius: 2).fill(Palette.colors[colorIndex])
                        .frame(width: 80 * fraction)
                }
                .frame(width: 80, height: 9)
                Text(String(format: "%.1f%%", fraction * 100))
                    .font(.caption).monospacedDigit().frame(width: 44, alignment: .trailing)
            }
            .frame(width: 130, alignment: .leading)
            Text(formatBytes(node.size)).monospacedDigit().frame(width: 80, alignment: .trailing)
            Text(node.isDirectory ? node.fileCount.formatted() : "")
                .monospacedDigit().foregroundStyle(.secondary).frame(width: 70, alignment: .trailing)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if node.isDirectory { toggle() } }
        .contextMenu { NodeMenu(node: node) }
    }
}

struct NodeMenu: View {
    @EnvironmentObject var model: AppModel
    let node: FileNode
    var body: some View {
        Button("Reveal in Finder") { model.revealInFinder(node) }
        Button("Open") { model.open(node) }
        Button("Copy Path") { model.copyPath(node) }
        if node.isDirectory { Button("Rescan from Here") { model.scan(node.url) } }
        Divider()
        Button("Move to Trash…", role: .destructive) { model.trash(node) }.disabled(node.parent == nil)
    }
}

// MARK: - Extension list

struct ExtensionListView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let total = max(model.root?.size ?? 1, 1)
        Table(model.extensionStats) {
            TableColumn("Ext") { s in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(s.color).frame(width: 12, height: 12)
                    Text(s.ext == "(none)" ? s.ext : ".\(s.ext)")
                }
            }
            TableColumn("Size") { s in Text(formatBytes(s.bytes)).monospacedDigit() }.width(70)
            TableColumn("%") { s in
                Text(String(format: "%.1f", Double(s.bytes) / Double(total) * 100)).monospacedDigit()
            }.width(40)
            TableColumn("Files") { s in Text(s.count.formatted()).monospacedDigit() }.width(60)
        }
    }
}
