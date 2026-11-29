import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Las copias optimizadas se guardan en esta subcarpeta, junto a cada original (los originales no se tocan).
let outputFolderName = "Optimizadas"
let supportedExtensions: Set<String> = ["png", "jpg", "jpeg"]
/// Clave de UserDefaults con el lado mayor máximo en píxeles (0 = tamaño original).
let maxSideKey = "maxSide"
let maxSideOptions: [(label: String, value: Int)] = [
    ("1920 px (web)", 1920), ("2560 px", 2560), ("3840 px (4K)", 3840), ("Tamaño original", 0)
]

@main
struct OptimizaImagenesApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("Optimiza Imágenes", id: "main") {
            ContentView(store: Store.shared)
                .frame(minWidth: 480, minHeight: 420)
        }
        .windowResizability(.contentMinSize)
    }
}

/// Recibe archivos soltados sobre el ícono del Dock o abiertos con "Abrir con".
final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in Store.shared.add(urls) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct Item: Identifiable {
    enum Status {
        case working
        case done(before: Int, after: Int)
        case unchanged(Int)
        case failed(String)
    }
    let id = UUID()
    let url: URL
    var status: Status = .working
}

@MainActor
final class Store: ObservableObject {
    static let shared = Store()
    @Published var items: [Item] = []

    var running: Int { items.filter { if case .working = $0.status { true } else { false } }.count }
    var savedBytes: Int {
        items.reduce(0) { if case let .done(b, a) = $1.status { $0 + b - a } else { $0 } }
    }

    func add(_ urls: [URL]) {
        let files = urls.flatMap(collect)
        guard !files.isEmpty else { NSSound.beep(); return }
        let new = files.map { Item(url: $0) }
        let side = UserDefaults.standard.object(forKey: maxSideKey) as? Int ?? 2560
        let maxSide = side > 0 ? side : nil
        items.insert(contentsOf: new, at: 0)
        Task {
            await withTaskGroup(of: (UUID, Item.Status).self) { group in
                var pending = new[...]
                func next() {
                    guard let item = pending.popFirst() else { return }
                    group.addTask { (item.id, await Self.process(item.url, maxSide: maxSide)) }
                }
                for _ in 0..<ProcessInfo.processInfo.activeProcessorCount { next() }
                for await (id, status) in group {
                    if let i = items.firstIndex(where: { $0.id == id }) { items[i].status = status }
                    next()
                }
            }
        }
    }

    /// Archivos admitidos dentro de lo soltado (recorre carpetas, salta las carpetas de salida).
    private func collect(_ url: URL) -> [URL] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return [] }
        if !isDir.boolValue {
            return supportedExtensions.contains(url.pathExtension.lowercased()) ? [url] : []
        }
        guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isDirectoryKey],
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var found: [URL] = []
        for case let file as URL in walker {
            if file.lastPathComponent == outputFolderName { walker.skipDescendants(); continue }
            if supportedExtensions.contains(file.pathExtension.lowercased()) { found.append(file) }
        }
        return found.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    nonisolated private static func process(_ url: URL, maxSide: Int?) async -> Item.Status {
        do {
            let original = try Data(contentsOf: url)
            let optimized = try Optimizer.optimize(original, maxSide: maxSide)
            let folder = url.deletingLastPathComponent().appendingPathComponent(outputFolderName, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // Si no se pudo reducir, se copia el original para que la carpeta quede completa.
            try (optimized ?? original).write(to: folder.appendingPathComponent(url.lastPathComponent), options: .atomic)
            if let optimized { return .done(before: original.count, after: optimized.count) }
            return .unchanged(original.count)
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}

struct ContentView: View {
    @ObservedObject var store: Store
    @State private var targeted = false
    @AppStorage(maxSideKey) private var maxSide = 2560

    var body: some View {
        VStack(spacing: 0) {
            dropZone.padding(16)
            if !store.items.isEmpty {
                Divider()
                List(store.items) { ItemRow(item: $0) }
                    .listStyle(.inset)
                Divider()
                footer
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            store.add(urls); return true
        } isTargeted: { targeted = $0 }
    }

    private var dropZone: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.stack")
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(targeted ? Color.accentColor : .secondary)
            Text("Arrastra aquí imágenes o carpetas")
                .font(.title3.weight(.medium))
            Text("PNG y JPG. Las copias optimizadas se guardan en una carpeta “\(outputFolderName)” junto a los originales.")
                .font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Picker("Tamaño máximo", selection: $maxSide) {
                    ForEach(maxSideOptions, id: \.value) { Text($0.label).tag($0.value) }
                }
                .fixedSize()
                .help("Si el lado mayor de una imagen supera este tamaño, se reduce. Es lo que más peso ahorra.")
                Button("Elegir…", action: choose)
                    .keyboardShortcut("o")
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 190)
        .background(RoundedRectangle(cornerRadius: 14)
            .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
            .foregroundStyle(targeted ? Color.accentColor : Color.secondary.opacity(0.4)))
        .background(RoundedRectangle(cornerRadius: 14)
            .fill(targeted ? Color.accentColor.opacity(0.08) : .clear))
    }

    private var footer: some View {
        HStack {
            if store.running > 0 {
                ProgressView().controlSize(.small)
                Text("Optimizando \(store.running)…")
            } else {
                Text("Ahorro total: \(bytes(store.savedBytes))")
            }
            Spacer()
            Button("Limpiar lista") { store.items.removeAll() }
                .disabled(store.running > 0)
        }
        .font(.callout)
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [.png, .jpeg, .folder]
        panel.prompt = "Optimizar"
        if panel.runModal() == .OK { store.add(panel.urls) }
    }
}

struct ItemRow: View {
    let item: Item

    var body: some View {
        HStack {
            icon.frame(width: 18)
            Text(item.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
            Spacer()
            detail.font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            if case .done = item.status {
                Button {
                    let out = item.url.deletingLastPathComponent()
                        .appendingPathComponent(outputFolderName).appendingPathComponent(item.url.lastPathComponent)
                    NSWorkspace.shared.activateFileViewerSelecting([out])
                } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless)
                .help("Mostrar en Finder")
            }
        }
    }

    @ViewBuilder private var icon: some View {
        switch item.status {
        case .working: ProgressView().controlSize(.small)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .unchanged: Image(systemName: "equal.circle").foregroundStyle(.secondary)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }

    @ViewBuilder private var detail: some View {
        switch item.status {
        case .working: Text("")
        case let .done(b, a):
            Text("\(bytes(b)) → \(bytes(a))  −\(Int((1 - Double(a) / Double(b)) * 100))%")
        case let .unchanged(b): Text("\(bytes(b))  ya optimizada")
        case let .failed(msg): Text(msg)
        }
    }
}

func bytes(_ n: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }
