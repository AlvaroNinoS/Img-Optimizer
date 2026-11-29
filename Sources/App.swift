import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Las copias optimizadas se guardan en esta subcarpeta, junto a cada original (los originales no se tocan).
/// El nombre depende del idioma ("Optimized" / "Optimizadas"); al recorrer carpetas se saltan ambos.
let outputFolderName = String(localized: "Optimized")
let outputFolderNames: Set<String> = [outputFolderName, "Optimized", "Optimizadas"]
let supportedExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "avif"]
/// Ajustes de redimensionado (UserDefaults).
let resizeModeKey = "resizeMode"   // "maxSide" o "percent"
let maxSideKey = "maxSide"         // lado mayor en px; 0 = tamaño original
let percentKey = "percent"         // 10…100
let formatKey = "format"           // "" = como el original; si no, Optimizer.Format.rawValue
let formatOptions: [(label: LocalizedStringKey, value: String)] = [
    ("Same as original", ""), ("WebP", "webp"), ("AVIF", "avif"), ("HEIC", "heic")
]

extension Optimizer.Format {
    /// Lo elegido en la ventana (nil = mantener el formato).
    static var current: Self? {
        let d = UserDefaults.standard
        // Versiones anteriores guardaban solo una casilla "Convertir a WebP".
        let raw = d.string(forKey: formatKey) ?? (d.bool(forKey: "webp") ? "webp" : "")
        return Self(rawValue: raw).flatMap { $0.isAvailable ? $0 : nil }
    }
}
let maxSideOptions: [(label: LocalizedStringKey, value: Int)] = [
    ("1920 px (web)", 1920), ("2560 px", 2560), ("3840 px (4K)", 3840), ("Original size", 0)
]

extension Optimizer.Resize {
    /// Lo elegido en la ventana.
    static var current: Self {
        let d = UserDefaults.standard
        if d.string(forKey: resizeModeKey) == "percent" {
            let p = d.object(forKey: percentKey) as? Int ?? 50
            return p < 100 ? .percent(p) : .none
        }
        let side = d.object(forKey: maxSideKey) as? Int ?? 2560
        return side > 0 ? .maxSide(side) : .none
    }
}

@main
struct ImgOptimizerApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("Img–Optimizer", id: "main") {
            ContentView(store: Store.shared)
                .frame(minWidth: 500, minHeight: 480)
        }
        .windowResizability(.contentMinSize)
    }
}

/// Recibe archivos soltados sobre el ícono del Dock, abiertos con "Abrir con" o enviados desde la
/// Acción rápida de Finder (Finder/*.workflow, que hace `open -b <id de la app> archivos…`).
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
    /// Nombre del archivo de salida (cambia la extensión al convertir de formato).
    let outputName: String
    var outputURL: URL {
        url.deletingLastPathComponent().appendingPathComponent(outputFolderName).appendingPathComponent(outputName)
    }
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
        let resize = Optimizer.Resize.current
        let format = Optimizer.Format.current
        let new = files.map { url in
            Item(url: url, outputName: format.map { url.deletingPathExtension().lastPathComponent + "." + $0.fileExtension }
                                       ?? url.lastPathComponent)
        }
        items.insert(contentsOf: new, at: 0)
        Task {
            await withTaskGroup(of: (UUID, Item.Status).self) { group in
                var pending = new[...]
                func next() {
                    guard let item = pending.popFirst() else { return }
                    group.addTask { (item.id, await Self.process(item, resize: resize, format: format)) }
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
            if outputFolderNames.contains(file.lastPathComponent) { walker.skipDescendants(); continue }
            if supportedExtensions.contains(file.pathExtension.lowercased()) { found.append(file) }
        }
        return found.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    nonisolated private static func process(_ item: Item, resize: Optimizer.Resize, format: Optimizer.Format?) async -> Item.Status {
        let url = item.url
        do {
            let original = try Data(contentsOf: url)
            let optimized = try Optimizer.optimize(original, resize: resize, to: format)
            let folder = url.deletingLastPathComponent().appendingPathComponent(outputFolderName, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // Si no se pudo reducir, se copia el original para que la carpeta quede completa.
            try (optimized ?? original).write(to: item.outputURL, options: .atomic)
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
    @AppStorage(resizeModeKey) private var resizeMode = "maxSide"
    @AppStorage(maxSideKey) private var maxSide = 2560
    @AppStorage(percentKey) private var percent = 50
    @State private var format = Optimizer.Format.current?.rawValue ?? ""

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
            Text("Drop images or folders here")
                .font(.title3.weight(.medium))
            Text("PNG, JPG, HEIC and AVIF. Optimized copies are saved in a “\(outputFolderName)” folder next to the originals.")
                .font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            resizeControls.padding(.top, 4)
            Picker("Format", selection: $format) {
                ForEach(formatOptions.filter { Optimizer.Format(rawValue: $0.value)?.isAvailable ?? true }, id: \.value) {
                    Text($0.label).tag($0.value)
                }
            }
            .fixedSize()
            .onChange(of: format) { UserDefaults.standard.set(format, forKey: formatKey) }
            .help("WebP and AVIF weigh much less than JPG or PNG and work in current browsers. HEIC is the iPhone photo format.")
            Button("Choose…", action: choose)
                .keyboardShortcut("o")
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 190)
        .background(RoundedRectangle(cornerRadius: 14)
            .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
            .foregroundStyle(targeted ? Color.accentColor : Color.secondary.opacity(0.4)))
        .background(RoundedRectangle(cornerRadius: 14)
            .fill(targeted ? Color.accentColor.opacity(0.08) : .clear))
    }

    private var resizeControls: some View {
        VStack(spacing: 10) {
            Picker("Resize", selection: $resizeMode) {
                Text("Max size").tag("maxSide")
                Text("Percentage").tag("percent")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Reducing the dimensions is what saves the most weight.")

            if resizeMode == "percent" {
                HStack(spacing: 10) {
                    Slider(value: Binding(get: { Double(percent) }, set: { percent = Int($0) }),
                           in: 10...100, step: 5) { Text("Percentage") }
                        .labelsHidden()
                        .frame(width: 220)
                    Text(verbatim: "\(percent) %")
                        .monospacedDigit()
                        .frame(width: 48, alignment: .trailing)
                }
                .help("Width and height are multiplied by this percentage. At 50 % the image weighs about a quarter.")
            } else {
                Picker("Longest side", selection: $maxSide) {
                    ForEach(maxSideOptions, id: \.value) { Text($0.label).tag($0.value) }
                }
                .fixedSize()
                .help("If an image's longest side is larger than this, it is scaled down.")
            }
        }
    }

    private var footer: some View {
        HStack {
            if store.running > 0 {
                ProgressView().controlSize(.small)
                Text("Optimizing \(store.running)…")
            } else {
                Text("Total saved: \(bytes(store.savedBytes))")
            }
            Spacer()
            Button("Clear list") { store.items.removeAll() }
                .disabled(store.running > 0)
        }
        .font(.callout)
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [.png, .jpeg, .heic, .heif, UTType("public.avif")!, .folder]
        panel.prompt = String(localized: "Optimize")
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
                    NSWorkspace.shared.activateFileViewerSelecting([item.outputURL])
                } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless)
                .help("Show in Finder")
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
        case .working: EmptyView()
        case let .done(b, a):
            let change = Int(((Double(a) / Double(b) - 1) * 100).rounded())
            Text(verbatim: "\(bytes(b)) → \(bytes(a))  \(change <= 0 ? "−\(-change)" : "+\(change)")%")
        case let .unchanged(b): Text("\(bytes(b))  already optimized")
        case let .failed(msg): Text(verbatim: msg)
        }
    }
}

func bytes(_ n: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }
