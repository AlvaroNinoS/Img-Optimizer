import Foundation
import ImageIO
import Accelerate
import UniformTypeIdentifiers
import zlib

/// Optimiza un PNG, JPEG, HEIC o AVIF y devuelve los datos más pequeños que consiga.
/// Si nada mejora el original, devuelve nil (salvo al convertir de formato, que siempre devuelve la conversión).
enum Optimizer {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ m: String) { errorDescription = m }
    }

    static let jpegQuality = 0.8
    static let webpQuality: Float = 80
    static let heicQuality = 0.6
    static let avifQuality = 0.65

    private static let heicTypes: Set<String> = ["public.heic", "public.heif"]
    private static let avifType = "public.avif"

    /// Formato al que convertir (nil = mantener el del original).
    enum Format: String, Sendable, CaseIterable {
        case webp, avif, heic
        var fileExtension: String { rawValue }

        /// WebP lo codifica libwebp (incluida en la app); AVIF y HEIC dependen de que ImageIO
        /// sepa escribirlos en esta versión de macOS.
        var isAvailable: Bool {
            switch self {
            case .webp: true
            case .avif: Optimizer.writableTypes.contains(Optimizer.avifType)
            case .heic: Optimizer.writableTypes.contains("public.heic")
            }
        }
    }

    static let writableTypes = Set(CGImageDestinationCopyTypeIdentifiers() as? [String] ?? [])
    /// Calidad mínima aceptada al reducir un PNG a 256 colores (PSNR en dB, medido tras suavizar el tramado).
    static let minPNGQuality = 38.0

    /// Cómo reducir las dimensiones antes de comprimir.
    enum Resize: Sendable {
        case none
        /// Lado mayor máximo en píxeles; las imágenes más pequeñas no se tocan.
        case maxSide(Int)
        /// Porcentaje de las dimensiones originales (1…100).
        case percent(Int)
    }

    static func optimize(_ data: Data, resize: Resize = .none, to format: Format? = nil) throws -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(src) as String?,
              var image = CGImageSourceCreateImageAtIndex(src, 0, nil)
        else { throw Failure(String(localized: "Couldn't read the image")) }
        var props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]

        let longest = max(image.width, image.height)
        let target: Int
        switch resize {
        case .none: target = longest
        case let .maxSide(side): target = min(side, longest)
        case let .percent(p): target = max(1, Int((Double(longest) * Double(min(max(p, 1), 100)) / 100).rounded()))
        }
        // Al convertir, se giran los píxeles en vez de confiar en la etiqueta de orientación EXIF.
        let rotated = (props[kCGImagePropertyOrientation] as? Int ?? 1) != 1
        if target < longest || (format != nil && rotated) {
            // La miniatura sale ya girada según la orientación EXIF, así que esa etiqueta deja de aplicar.
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                         kCGImageSourceCreateThumbnailWithTransform: true,
                                         kCGImageSourceShouldCacheImmediately: true,
                                         kCGImageSourceThumbnailMaxPixelSize: target]
            guard let small = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
            else { throw Failure(String(localized: "Couldn't resize the image")) }
            image = small
            props[kCGImagePropertyOrientation] = nil
        }

        let isPNG = type == UTType.png.identifier
        guard isPNG || type == UTType.jpeg.identifier || heicTypes.contains(type) || type == avifType
        else { throw Failure(String(localized: "Unsupported format")) }

        if let format, !format.isAvailable {
            throw Failure(String(localized: "This macOS version can't create this format"))
        }
        switch format {
        case .webp: return try webp(image, tryLossless: isPNG)
        case .avif: return try required(reencode(image, as: avifType, quality: avifQuality, props: props))
        case .heic: return try required(reencode(image, as: "public.heic", quality: heicQuality, props: props))
        case nil: break
        }

        var candidates: [Data] = []
        if isPNG {
            if let d = palettePNG(image, props: props) { candidates.append(d) }
            if let d = reencode(image, as: type, quality: nil, props: props) { candidates.append(d) }
        } else {
            let quality = heicTypes.contains(type) ? heicQuality : type == avifType ? avifQuality : jpegQuality
            if let d = reencode(image, as: type, quality: quality, props: props) { candidates.append(d) }
        }
        guard let best = candidates.min(by: { $0.count < $1.count }), best.count < data.count else { return nil }
        return best
    }

    // MARK: - Re-codificación con ImageIO (quita metadatos; conserva orientación, perfil de color y DPI)

    private static func required(_ data: Data?) throws -> Data {
        guard let data else { throw Failure(String(localized: "Couldn't convert the image")) }
        return data
    }

    /// `quality`: calidad con pérdida (0…1); nil para formatos sin pérdida como PNG.
    private static func reencode(_ image: CGImage, as type: String, quality: Double?, props: [CFString: Any]) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, type as CFString, 1, nil) else { return nil }
        var opts: [CFString: Any] = [:]
        for key in [kCGImagePropertyOrientation, kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight] {
            if let v = props[key] { opts[key] = v }
        }
        if let quality { opts[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(dest, image, opts as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    // MARK: - WebP (libwebp)

    /// Codifica en WebP con pérdida. Para PNG prueba también sin pérdida y se queda con esa versión
    /// si no pesa más de un 25 % extra (gráficos, textos, logos se ven mejor así).
    private static func webp(_ image: CGImage, tryLossless: Bool) throws -> Data {
        let w = image.width, h = image.height
        guard w <= 16383, h <= 16383 else { throw Failure(String(localized: "WebP supports at most 16383 px per side")) }
        // WebP no lleva perfil de color: se convierte a sRGB con alfa sin premultiplicar.
        guard let format = vImage_CGImageFormat(bitsPerComponent: 8, bitsPerPixel: 32,
                                                colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue)),
              let buffer = try? vImage_Buffer(cgImage: image, format: format)
        else { throw Failure(String(localized: "Couldn't prepare the image for WebP")) }
        defer { buffer.free() }
        let rgba = buffer.data.assumingMemoryBound(to: UInt8.self)
        let stride = Int32(buffer.rowBytes)

        func encode(_ lossless: Bool) -> Data? {
            var out: UnsafeMutablePointer<UInt8>?
            let size = lossless
                ? WebPEncodeLosslessRGBA(rgba, Int32(w), Int32(h), stride, &out)
                : WebPEncodeRGBA(rgba, Int32(w), Int32(h), stride, webpQuality, &out)
            defer { WebPFree(out) }
            guard size > 0, let out else { return nil }
            return Data(bytes: out, count: size)
        }
        guard let lossy = encode(false) else { throw Failure(String(localized: "Couldn't create the WebP file")) }
        if tryLossless, let lossless = encode(true), Double(lossless.count) <= Double(lossy.count) * 1.25 {
            return lossless
        }
        return lossy
    }

    // MARK: - PNG con paleta (sin pérdida si hay ≤256 colores; si no, cuantización con tramado)

    private static func palettePNG(_ image: CGImage, props: [CFString: Any]) -> Data? {
        guard image.bitsPerComponent <= 8, var space = image.colorSpace else { return nil }
        if space.model == .indexed, let base = space.baseColorSpace { space = base }
        guard space.model == .rgb,
              let format = vImage_CGImageFormat(bitsPerComponent: 8, bitsPerPixel: 32, colorSpace: space,
                                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue)),
              let buffer = try? vImage_Buffer(cgImage: image, format: format)
        else { return nil }
        defer { buffer.free() }

        let w = Int(buffer.width), h = Int(buffer.height)
        var px = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            let row = buffer.data.advanced(by: y * buffer.rowBytes)
            px.withUnsafeMutableBytes { $0.baseAddress!.advanced(by: y * w * 4).copyMemory(from: row, byteCount: w * 4) }
        }

        let result = exactPalette(px) ?? Quantizer(pixels: px, width: w, height: h).run()
        guard let (palette, indices) = result else { return nil }

        let icc = space.name == CGColorSpace.sRGB ? nil : space.copyICCData() as Data?
        var dpi: (Double, Double)?
        if let x = props[kCGImagePropertyDPIWidth] as? Double, let y = props[kCGImagePropertyDPIHeight] as? Double,
           x != 72 || y != 72 { dpi = (x, y) }
        return PNGWriter.indexed(width: w, height: h, palette: palette, indices: indices, icc: icc, dpi: dpi)
    }

    /// Si la imagen tiene 256 colores o menos, paleta exacta (sin pérdida).
    private static func exactPalette(_ px: [UInt8]) -> ([SIMD4<UInt8>], [UInt8])? {
        var lookup: [UInt32: UInt8] = [:]
        var palette: [SIMD4<UInt8>] = []
        var indices = [UInt8](repeating: 0, count: px.count / 4)
        for i in 0..<indices.count {
            let c = SIMD4(px[i*4], px[i*4+1], px[i*4+2], px[i*4+3])
            let key = UInt32(c.x) << 24 | UInt32(c.y) << 16 | UInt32(c.z) << 8 | UInt32(c.w)
            if let idx = lookup[key] { indices[i] = idx; continue }
            if palette.count == 256 { return nil }
            lookup[key] = UInt8(palette.count)
            indices[i] = UInt8(palette.count)
            palette.append(c)
        }
        return (palette, indices)
    }
}

// MARK: - Cuantización: median cut + k-means sobre un histograma reducido, mapeo con Floyd–Steinberg

private struct Quantizer {
    let pixels: [UInt8]
    let width: Int
    let height: Int

    private struct Cell { var c: SIMD4<Float>; var n: Float }

    /// Valor premultiplicado (RGB × alfa) en 0…255, para que los píxeles casi transparentes pesen poco.
    private static func premul(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8) -> SIMD4<Float> {
        let af = Float(a) / 255
        return SIMD4(Float(r) * af, Float(g) * af, Float(b) * af, Float(a))
    }
    private static func key(_ c: SIMD4<Float>) -> Int {
        func q(_ v: Float) -> Int { Int(min(max(v, 0), 255)) >> 3 }
        let r = q(c.x) << 15, g = q(c.y) << 10, b = q(c.z) << 5
        return r | g | b | q(c.w)
    }

    func run() -> ([SIMD4<UInt8>], [UInt8])? {
        let n = width * height
        // Histograma 5 bits por canal.
        var sums = [SIMD4<Float>](repeating: .zero, count: 1 << 20)
        var counts = [Float](repeating: 0, count: 1 << 20)
        var hasClear = false
        for i in 0..<n {
            let a = pixels[i*4+3]
            if a == 0 { hasClear = true; continue }
            let c = Self.premul(pixels[i*4], pixels[i*4+1], pixels[i*4+2], a)
            let k = Self.key(c)
            sums[k] += c; counts[k] += 1
        }
        var cells: [Cell] = []
        for k in 0..<counts.count where counts[k] > 0 { cells.append(Cell(c: sums[k] / counts[k], n: counts[k])) }
        guard !cells.isEmpty else { return nil }

        var palette = medianCut(&cells, colors: hasClear ? 255 : 256)
        refine(cells, &palette)
        if hasClear { palette.insert(.zero, at: 0) }

        // Mapeo con tramado.
        var cache = [Int16](repeating: -1, count: 1 << 20)
        func nearest(_ c: SIMD4<Float>) -> Int {
            let k = Self.key(c)
            if cache[k] >= 0 { return Int(cache[k]) }
            var best = 0, bestD = Float.infinity
            for (j, p) in palette.enumerated() where !(hasClear && j == 0) {
                let d = ((p - c) * (p - c)).sum()
                if d < bestD { bestD = d; best = j }
            }
            cache[k] = Int16(best)
            return best
        }
        let strength: Float = 0.85
        var indices = [UInt8](repeating: 0, count: n)
        var errCur = [SIMD4<Float>](repeating: .zero, count: width + 2)
        var errNext = errCur
        for y in 0..<height {
            for x in 0..<width {
                let i = y * width + x
                let a = pixels[i*4+3]
                if a == 0 { indices[i] = 0; continue }
                let orig = Self.premul(pixels[i*4], pixels[i*4+1], pixels[i*4+2], a)
                let want = (orig + errCur[x+1] * strength).clamped(lowerBound: .zero, upperBound: SIMD4(repeating: 255))
                let j = nearest(want)
                indices[i] = UInt8(j)
                let e = want - palette[j]
                errCur[x+2] += e * (7/16)
                errNext[x] += e * (3/16)
                errNext[x+1] += e * (5/16)
                errNext[x+2] += e * (1/16)
            }
            swap(&errCur, &errNext)
            for k in errNext.indices { errNext[k] = .zero }
        }

        guard psnr(palette, indices) >= Optimizer.minPNGQuality else { return nil }

        let out = palette.map { p -> SIMD4<UInt8> in
            guard p.w >= 0.5 else { return .zero }
            func u(_ v: Float) -> UInt8 { UInt8(min(max(v.rounded(), 0), 255)) }
            return SIMD4(u(p.x * 255 / p.w), u(p.y * 255 / p.w), u(p.z * 255 / p.w), u(p.w))
        }
        return (out, indices)
    }

    private func medianCut(_ cells: inout [Cell], colors: Int) -> [SIMD4<Float>] {
        func stats(_ r: Range<Int>) -> (mean: SIMD4<Float>, sse: SIMD4<Float>) {
            var s = SIMD4<Float>.zero, s2 = SIMD4<Float>.zero, n: Float = 0
            for i in r { s += cells[i].c * cells[i].n; s2 += cells[i].c * cells[i].c * cells[i].n; n += cells[i].n }
            let mean = s / n
            return (mean, s2 - mean * mean * n)
        }
        var boxes: [Range<Int>] = [0..<cells.count]
        while boxes.count < colors {
            var pick = -1, pickScore: Float = 0, axis = 0
            for (b, r) in boxes.enumerated() where r.count > 1 {
                let sse = stats(r).sse
                if sse.sum() > pickScore {
                    pickScore = sse.sum(); pick = b
                    axis = (0..<4).max { sse[$0] < sse[$1] }!
                }
            }
            if pick < 0 { break }
            let r = boxes[pick]
            cells[r].sort { $0.c[axis] < $1.c[axis] }
            let total = cells[r].reduce(0) { $0 + $1.n }
            var acc: Float = 0, cut = r.lowerBound + 1
            for i in r { acc += cells[i].n; if acc >= total / 2 { cut = min(max(i + 1, r.lowerBound + 1), r.upperBound - 1); break } }
            boxes[pick] = r.lowerBound..<cut
            boxes.append(cut..<r.upperBound)
        }
        return boxes.map { stats($0).mean }
    }

    private func refine(_ cells: [Cell], _ palette: inout [SIMD4<Float>]) {
        for _ in 0..<3 {
            var s = [SIMD4<Float>](repeating: .zero, count: palette.count)
            var n = [Float](repeating: 0, count: palette.count)
            for cell in cells {
                var best = 0, bestD = Float.infinity
                for (j, p) in palette.enumerated() {
                    let d = ((p - cell.c) * (p - cell.c)).sum()
                    if d < bestD { bestD = d; best = j }
                }
                s[best] += cell.c * cell.n; n[best] += cell.n
            }
            for j in palette.indices where n[j] > 0 { palette[j] = s[j] / n[j] }
        }
    }

    /// PSNR entre original y resultado, comparando bloques de 2×2 promediados (así el tramado no penaliza).
    private func psnr(_ palette: [SIMD4<Float>], _ indices: [UInt8]) -> Double {
        var se: Double = 0, count = 0
        var y = 0
        while y + 1 < height {
            var x = 0
            while x + 1 < width {
                var a = SIMD4<Float>.zero, b = SIMD4<Float>.zero
                for (dx, dy) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
                    let i = (y + dy) * width + x + dx
                    a += Self.premul(pixels[i*4], pixels[i*4+1], pixels[i*4+2], pixels[i*4+3])
                    b += palette[Int(indices[i])]
                }
                let d = (a - b) / 4
                se += Double((d * d).sum()); count += 4
                x += 2
            }
            y += 2
        }
        guard count > 0, se > 0 else { return .infinity }
        return 10 * log10(255 * 255 / (se / Double(count)))
    }
}

// MARK: - Escritor de PNG indexado

private enum PNGWriter {
    static func indexed(width: Int, height: Int, palette: [SIMD4<UInt8>], indices: [UInt8],
                        icc: Data?, dpi: (Double, Double)?) -> Data? {
        // Entradas con transparencia primero, para que tRNS sea lo más corto posible.
        let order = palette.indices.sorted { (palette[$0].w < 255 ? 0 : 1, $0) < (palette[$1].w < 255 ? 0 : 1, $1) }
        var remap = [UInt8](repeating: 0, count: palette.count)
        for (new, old) in order.enumerated() { remap[old] = UInt8(new) }
        let sorted = order.map { palette[$0] }

        let depth = palette.count <= 2 ? 1 : palette.count <= 4 ? 2 : palette.count <= 16 ? 4 : 8
        let perByte = 8 / depth
        let rowBytes = (width + perByte - 1) / perByte
        var raw = [UInt8](repeating: 0, count: (rowBytes + 1) * height)
        for y in 0..<height {
            let base = y * (rowBytes + 1) + 1 // byte 0 de la fila = filtro 0 (ninguno)
            for x in 0..<width {
                let v = remap[Int(indices[y * width + x])]
                let shift = 8 - depth * (x % perByte + 1)
                raw[base + x / perByte] |= v << shift
            }
        }

        var png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        var ihdr = Data(); ihdr.be32(width); ihdr.be32(height); ihdr.append(contentsOf: [UInt8(depth), 3, 0, 0, 0])
        png.chunk("IHDR", ihdr)
        if let icc, let z = deflate(Array(icc)) {
            var d = Data("ICC Profile".utf8); d.append(contentsOf: [0, 0]); d.append(z)
            png.chunk("iCCP", d)
        }
        if let dpi {
            var d = Data(); d.be32(Int((dpi.0 / 0.0254).rounded())); d.be32(Int((dpi.1 / 0.0254).rounded())); d.append(1)
            png.chunk("pHYs", d)
        }
        png.chunk("PLTE", Data(sorted.flatMap { [$0.x, $0.y, $0.z] }))
        let alphas = sorted.prefix { $0.w < 255 }.map { $0.w }
        if !alphas.isEmpty { png.chunk("tRNS", Data(alphas)) }
        guard let z = deflate(raw) else { return nil }
        png.chunk("IDAT", z)
        png.chunk("IEND", Data())
        return png
    }

    private static func deflate(_ bytes: [UInt8]) -> Data? {
        var len = compressBound(uLong(bytes.count))
        var out = [UInt8](repeating: 0, count: Int(len))
        guard compress2(&out, &len, bytes, uLong(bytes.count), 9) == Z_OK else { return nil }
        return Data(out.prefix(Int(len)))
    }
}

private extension Data {
    mutating func be32(_ v: Int) { append(contentsOf: Swift.withUnsafeBytes(of: UInt32(v).bigEndian, Array.init)) }
    mutating func chunk(_ type: String, _ body: Data) {
        be32(body.count)
        let typed = Data(type.utf8) + body
        append(typed)
        let crc = typed.withUnsafeBytes { crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt(typed.count)) }
        be32(Int(crc))
    }
}
