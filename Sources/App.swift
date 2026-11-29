import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Las copias optimizadas se guardan en esta subcarpeta, junto a cada original (los originales no se tocan).
let outputFolderName = "Optimizadas"
let supportedExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "avif"]
/// Ajustes de redimensionado (UserDefaults).
let resizeModeKey = "resizeMode"   // "maxSide" o "percent"
let maxSideKey = "maxSide"         // lado mayor en px; 0 = tamaño original
let percentKey = "percent"         // 10…100
let formatKey = "format"           // "" = como el original; si no, Optimizer.Format.rawValue
let formatOptions: [(label: String, value: String)] = [
    ("Igual que el original", ""), ("WebP", "webp"), ("AVIF", "avif"), ("HEIC", "heic")
]

extension Optimizer.Format {
    /// Lo elegido en la ventana (nil = mantener el formato).
    static var current: Self? {
        let d = UserDefaults.standard
        // Versiones anteriores guardaban solo una casilla "Convertir a WebP".
        let raw = d.string(forKey: formatKey) ?? (d.bool(forKey: "webp") ? "webp" : "")
        return Self(rawValue: raw)
    }
}
let maxSideOptions: [(label: String, value: Int)] = [
    ("1920 px (web)", 1920), ("2560 px", 2560), ("3840 px (4K)", 3840), ("Tamaño original", 0)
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
struct OptimizaImagenesApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("Optimiza Imágenes", id: "main") {
            ContentView(store: Store.shared)
                .frame(minWidth: 500, minHeight: 480)
        }
        .windowResizability(.contentMinSize)
    }
}

/// Recibe archivos soltados sobre el ícono del Dock, abiertos con "Abrir con" o enviados desde el
/// menú de clic derecho de Finder (servicio "Optimizar imágenes", declarado en Info.plist).
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // El nombre debe coincidir con NSPortName en Info.plist.
        NSRegisterServicesProvider(self, "OptimizaImagenes")
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in Store.shared.add(urls) }
    }
    @objc(optimizeImages:userData:error:)
    func optimizeImages(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        NSApp.activate()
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
            if file.lastPathComponent == outputFolderName { walker.skipDescendants(); continue }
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
            Text("Arrastra aquí imágenes o carpetas")
                .font(.title3.weight(.medium))
            Text("PNG, JPG, HEIC y AVIF. Las copias optimizadas se guardan en una carpeta “\(outputFolderName)” junto a los originales.")
                .font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            resizeControls.padding(.top, 4)
            Picker("Formato", selection: $format) {
                ForEach(formatOptions, id: \.value) { Text($0.label).tag($0.value) }
            }
            .fixedSize()
            .onChange(of: format) { UserDefaults.standard.set(format, forKey: formatKey) }
            .help("WebP y AVIF pesan bastante menos que JPG o PNG y los leen los navegadores actuales. HEIC es el formato de las fotos del iPhone.")
            Button("Elegir…", action: choose)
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
            Picker("Redimensionar", selection: $resizeMode) {
                Text("Tamaño máximo").tag("maxSide")
                Text("Porcentaje").tag("percent")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Reducir las dimensiones es lo que más peso ahorra.")

            if resizeMode == "percent" {
                HStack(spacing: 10) {
                    Slider(value: Binding(get: { Double(percent) }, set: { percent = Int($0) }),
                           in: 10...100, step: 5) { Text("Porcentaje") }
                        .labelsHidden()
                        .frame(width: 220)
                    Text("\(percent) %")
                        .monospacedDigit()
                        .frame(width: 48, alignment: .trailing)
                }
                .help("Ancho y alto se multiplican por este porcentaje. Al 50 % la imagen pesa en torno a la cuarta parte.")
            } else {
                Picker("Lado mayor", selection: $maxSide) {
                    ForEach(maxSideOptions, id: \.value) { Text($0.label).tag($0.value) }
                }
                .fixedSize()
                .help("Si el lado mayor de una imagen supera este tamaño, se reduce.")
            }
        }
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
        panel.allowedContentTypes = [.png, .jpeg, .heic, .heif, UTType("public.avif")!, .folder]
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
                    NSWorkspace.shared.activateFileViewerSelecting([item.outputURL])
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
            let change = Int(((Double(a) / Double(b) - 1) * 100).rounded())
            Text("\(bytes(b)) → \(bytes(a))  \(change <= 0 ? "−\(-change)" : "+\(change)")%")
        case let .unchanged(b): Text("\(bytes(b))  ya optimizada")
        case let .failed(msg): Text(msg)
        }
    }
}

func bytes(_ n: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }
