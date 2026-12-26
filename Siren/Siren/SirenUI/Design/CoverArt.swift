import CoreImage
import CryptoKit
import Nuke
import SirenInk
import SwiftUI
import UIKit
import Vision

// Demo covers are drawn in SwiftUI so the review build needs no server. In the app the color image
// comes from Audiobookshelf and the sketch is made from it by `SketchFilter`.

enum CoverLayout: Hashable { case saltRoad, sunSea, mountains, tree, moonHills, tower, ship, waves }

struct CoverPalette: Hashable {
  let sky: UInt32, sun: UInt32, mid: UInt32, deep: UInt32, title: UInt32, byline: UInt32

  static let slateSea = CoverPalette(
    sky: 0xC9D6DF,
    sun: 0xF2B33D,
    mid: 0x3B5B73,
    deep: 0x22384A,
    title: 0x1E2C38,
    byline: 0x3B5B73
  )
  static let midnight = CoverPalette(
    sky: 0x1D2A44,
    sun: 0xF4C95D,
    mid: 0x3C5A8C,
    deep: 0x0F1830,
    title: 0xF4EEDD,
    byline: 0xF4C95D
  )
  static let orchard = CoverPalette(
    sky: 0xF1E3C4,
    sun: 0xC8402B,
    mid: 0x4F7A4A,
    deep: 0x8B6A3E,
    title: 0x3A2A1A,
    byline: 0x8B6A3E
  )
  static let ember = CoverPalette(
    sky: 0x1E1A1A,
    sun: 0xE4572E,
    mid: 0x6B2A1F,
    deep: 0x3A1712,
    title: 0xF2E6D8,
    byline: 0xF2A33A
  )
  static let dusk = CoverPalette(
    sky: 0x2E2440,
    sun: 0xF1D9A0,
    mid: 0x5B3F6B,
    deep: 0x8E5A7A,
    title: 0xF1D9A0,
    byline: 0xE8B9C6
  )
  static let rose = CoverPalette(
    sky: 0xF3D5CF,
    sun: 0xB23A48,
    mid: 0x6B4F7A,
    deep: 0x3A2E46,
    title: 0x3A2E46,
    byline: 0x8A3A48
  )
  static let forest = CoverPalette(
    sky: 0xDCE6D2,
    sun: 0xE0703A,
    mid: 0x3F6B4F,
    deep: 0x2A4A38,
    title: 0x20352A,
    byline: 0x3F6B4F
  )
}

struct CoverSpec: Hashable {
  var layout: CoverLayout
  var palette: CoverPalette
  var title: String
  var author: String

  static let saltRoad = CoverSpec(
    layout: .saltRoad,
    palette: .slateSea,
    title: "The Salt Road",
    author: "Mara Kessling"
  )

  /// A drawn jacket for a book with no server cover. The ID picks the layout and palette.
  static func placeholder(id: String, title: String, author: String) -> CoverSpec {
    let layouts: [CoverLayout] = [.sunSea, .mountains, .tree, .moonHills, .tower, .ship, .waves]
    let palettes: [CoverPalette] = [.slateSea, .midnight, .orchard, .ember, .dusk, .rose, .forest]
    let seed = id.sirenSeed
    return CoverSpec(
      layout: layouts[seed % layouts.count],
      palette: palettes[(seed / layouts.count) % palettes.count],
      title: title,
      author: author
    )
  }
}

/// The full-color jacket, drawn on a 100 x 100 grid.
struct CoverArtwork: View {
  let spec: CoverSpec

  var body: some View {
    Canvas { ctx, size in
      let s = size.width / 100
      let p = spec.palette

      let titleColor = spec.layout == .saltRoad ? Color(sirenHex: 0x163F45) : Color(sirenHex: p.title)
      let bylineColor = spec.layout == .saltRoad ? Color(sirenHex: 0x7A3A20) : Color(sirenHex: p.byline)
      let unbounded = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
      func titleLine(_ text: String, _ points: Double) -> GraphicsContext.ResolvedText {
        ctx.resolve(
          Text(text)
            .font(.system(size: points * s, weight: .semibold, design: .serif))
            .tracking(0.4 * s)
            .foregroundColor(titleColor)
        )
      }
      func wrap(_ points: Double) -> [String] {
        var lines: [String] = []
        for word in spec.title.uppercased().split(separator: " ").map(String.init) {
          if let last = lines.last, titleLine(last + " " + word, points).measure(in: unbounded).width <= 84 * s {
            lines[lines.count - 1] = last + " " + word
          } else {
            lines.append(word)
          }
        }
        return lines
      }
      // Largest size that keeps the title to two lines.
      let titlePoints = [9.8, 8.6, 7.4, 6.6].first { wrap($0).count <= 2 } ?? 6.6
      let lines = wrap(titlePoints)
      let byline = ctx.resolve(
        Text(spec.author.uppercased())
          .font(.system(size: 5.2 * s, weight: .semibold))
          .tracking(1.5 * s)
          .foregroundColor(bylineColor)
      )
      let lineHeights = lines.map { titleLine($0, titlePoints).measure(in: unbounded).height * 0.92 }
      let blockBottom = 9 + (lineHeights.reduce(0, +) + byline.measure(in: unbounded).height) / s + 2.5
      let artOffset = max(0, blockBottom + 2 - 31)

      let background = spec.layout == .saltRoad ? 0xEAD3A0 : p.sky
      ctx.fill(Path(CGRect(x: 0, y: 0, width: 100 * s, height: 100 * s)), with: .color(Color(sirenHex: background)))
      var art = ctx
      art.translateBy(x: 0, y: artOffset * s)
      JacketArt(ctx: art, s: s, p: p).draw(spec.layout)

      var y = 9 * s
      for (line, height) in zip(lines, lineHeights) {
        ctx.draw(titleLine(line, titlePoints), at: CGPoint(x: 50 * s, y: y), anchor: .top)
        y += height
      }
      ctx.draw(byline, at: CGPoint(x: 50 * s, y: y + 2.5 * s), anchor: .top)
    }
    .aspectRatio(1, contentMode: .fit)
  }
}

/// The picture on a jacket, below its title.
private struct JacketArt {
  let ctx: GraphicsContext
  /// The size of a grid square.
  let s: CGFloat
  let p: CoverPalette

  func draw(_ layout: CoverLayout) {
    switch layout {
    case .saltRoad: saltRoad()
    case .sunSea: sunSea()
    case .mountains: mountains()
    case .tree: tree()
    case .moonHills: moonHills()
    case .tower: tower()
    case .ship: ship()
    case .waves: waves()
    }
  }

  private func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect {
    CGRect(x: x * s, y: y * s, width: w * s, height: h * s)
  }

  private func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * s, y: y * s) }

  private func fill(_ path: Path, _ hex: UInt32) { ctx.fill(path, with: .color(Color(sirenHex: hex))) }

  private func saltRoad() {
    fill(Path(rect(0, 0, 100, 100)), 0xEAD3A0)
    fill(Path(ellipseIn: rect(51, 35, 30, 30)), 0xC0522B)
    fill(Path(rect(0, 50, 100, 50)), 0x1E6971)
    fill(Path(rect(0, 50, 100, 5)), 0x2C7C83)
    for r in [
      (52.0, 53.4, 9.0, 1.6), (68, 53.4, 11, 1.6), (55, 58.6, 5, 1.5), (70, 58.6, 7, 1.5), (73, 64, 3, 1.4),
    ] {
      fill(Path(rect(r.0, r.1, r.2, r.3)), 0xE39A66)
    }
    var left = Path()
    left.move(to: pt(0, 79))
    left.addCurve(to: pt(37, 87), control1: pt(13, 76), control2: pt(25, 78))
    left.addLines([pt(34, 100), pt(0, 100)])
    fill(left, 0xD6AE6E)
    var right = Path()
    right.move(to: pt(100, 75))
    right.addCurve(to: pt(60, 87), control1: pt(86, 75), control2: pt(72, 79))
    right.addLines([pt(63, 100), pt(100, 100)])
    fill(right, 0xC2914F)
    var road = Path()
    road.addLines([pt(28, 100), pt(63.5, 50.5), pt(64.5, 50.5), pt(58, 100)])
    fill(road, 0xF4EAD2)
    var dash = Path()
    dash.move(to: pt(43, 100))
    dash.addLine(to: pt(64, 50.5))
    ctx.stroke(
      dash,
      with: .color(Color(sirenHex: 0xC0522B)),
      style: StrokeStyle(lineWidth: 0.8 * s, dash: [2.4 * s, 2.4 * s])
    )
  }

  private func sunSea() {
    fill(Path(rect(0, 0, 100, 100)), p.sky)
    fill(Path(ellipseIn: rect(30, 40, 40, 40)), p.sun)
    fill(Path(rect(0, 62, 100, 38)), p.mid)
    for i in 0..<5 { fill(Path(rect(18 + Double(i) * 3, 68 + Double(i) * 6, 64 - Double(i) * 6, 1.6)), p.sun) }
  }

  private func mountains() {
    fill(Path(rect(0, 0, 100, 100)), p.sky)
    fill(Path(ellipseIn: rect(62, 34, 16, 16)), p.sun)
    var back = Path()
    back.addLines([pt(0, 78), pt(28, 46), pt(46, 66), pt(68, 40), pt(100, 74), pt(100, 100), pt(0, 100)])
    fill(back, p.mid)
    var front = Path()
    front.addLines([pt(0, 88), pt(22, 70), pt(40, 84), pt(62, 64), pt(100, 90), pt(100, 100), pt(0, 100)])
    fill(front, p.deep)
  }

  private func tree() {
    fill(Path(rect(0, 0, 100, 100)), p.sky)
    fill(Path(rect(0, 82, 100, 18)), p.deep)
    fill(Path(rect(47, 58, 6, 26)), p.deep)
    fill(Path(ellipseIn: rect(26, 34, 48, 36)), p.mid)
    for c in [(36.0, 46.0), (52, 40), (60, 54), (44, 58), (30, 54)] {
      fill(Path(ellipseIn: rect(c.0, c.1, 5, 5)), p.sun)
    }
  }

  private func moonHills() {
    fill(Path(rect(0, 0, 100, 100)), p.sky)
    fill(Path(ellipseIn: rect(56, 34, 22, 22)), p.sun)
    fill(Path(ellipseIn: rect(62, 31, 20, 20)), p.sky)
    var hill = Path()
    hill.move(to: pt(0, 76))
    hill.addCurve(to: pt(100, 70), control1: pt(30, 58), control2: pt(66, 86))
    hill.addLines([pt(100, 100), pt(0, 100)])
    fill(hill, p.mid)
    var low = Path()
    low.move(to: pt(0, 90))
    low.addCurve(to: pt(100, 84), control1: pt(40, 78), control2: pt(70, 96))
    low.addLines([pt(100, 100), pt(0, 100)])
    fill(low, p.deep)
    fill(Path(rect(30, 80, 3, 8)), p.sun)
  }

  private func tower() {
    fill(Path(rect(0, 0, 100, 100)), p.sky)
    fill(Path(rect(0, 74, 100, 26)), p.mid)
    var tower = Path()
    tower.addLines([pt(44, 80), pt(47, 44), pt(53, 44), pt(56, 80)])
    fill(tower, p.deep)
    fill(Path(rect(45.5, 38, 9, 6)), p.sun)
    var roof = Path()
    roof.addLines([pt(44, 38), pt(50, 31), pt(56, 38)])
    fill(roof, p.deep)
    var beam = Path()
    beam.addLines([pt(55, 40), pt(100, 30), pt(100, 46)])
    ctx.fill(beam, with: .color(Color(sirenHex: p.sun).opacity(0.45)))
  }

  private func ship() {
    fill(Path(rect(0, 0, 100, 100)), p.sky)
    fill(Path(ellipseIn: rect(66, 32, 14, 14)), p.sun)
    fill(Path(rect(0, 70, 100, 30)), p.deep)
    var hull = Path()
    hull.addLines([pt(30, 68), pt(70, 68), pt(64, 76), pt(36, 76)])
    fill(hull, p.mid)
    var sail = Path()
    sail.addLines([pt(50, 40), pt(50, 66), pt(34, 66)])
    fill(sail, p.title)
    var sail2 = Path()
    sail2.addLines([pt(52, 44), pt(52, 66), pt(64, 66)])
    fill(sail2, p.sun)
  }

  private func waves() {
    fill(Path(rect(0, 0, 100, 100)), p.sky)
    for i in 0..<4 {
      let y = 52 + Double(i) * 12
      var wave = Path()
      wave.move(to: pt(0, y))
      for k in 0..<5 {
        let x = Double(k) * 20
        wave.addQuadCurve(to: pt(x + 20, y), control: pt(x + 10, y - 7))
      }
      wave.addLines([pt(100, 100), pt(0, 100)])
      fill(wave, i % 2 == 0 ? p.mid : p.deep)
    }
  }
}

/// Pen drawing of any cover image, made on the device. It sits on opaque paper, so it looks the same
/// on light and dark screens. With `wash`, the paper carries a faint wash of the cover's own colors.
nonisolated enum SketchFilter {
  private static let context = CIContext(options: [.cacheIntermediates: false])
  private static let paper = SIMD3<Float>(236, 234, 228)
  private static let ink = SIMD3<Float>(41, 42, 46)

  static func sketch(_ image: UIImage, wash: Bool = false) -> UIImage? {
    guard let cover = image.cgImage else { return nil }
    let width = cover.width
    let height = cover.height
    guard width > 16, height > 16, let pixels = pixels(of: cover, width: width, height: height) else { return nil }
    let drawing = PenDrawing(pixels: pixels, width: width, height: height, words: words(on: cover))
    var result = wash ? washed(cover) : nil
    if result == nil {
      result = [UInt8](repeating: 255, count: width * height * 4)
      for i in 0..<width * height { set(&result!, i, paper) }
    }
    guard var result else { return nil }
    for i in 0..<width * height {
      let under = SIMD3(Float(result[i * 4]), Float(result[i * 4 + 1]), Float(result[i * 4 + 2]))
      set(&result, i, under + (ink - under) * drawing.ink[i])
    }
    guard let out = bitmap(&result, width, height, { $0.makeImage() }) else { return nil }
    return UIImage(cgImage: out, scale: image.scale, orientation: .up)
  }

  @inline(__always) private static func set(_ pixels: inout [UInt8], _ i: Int, _ color: SIMD3<Float>) {
    pixels[i * 4] = UInt8(color.x)
    pixels[i * 4 + 1] = UInt8(color.y)
    pixels[i * 4 + 2] = UInt8(color.z)
  }

  /// The words printed on the cover. None when they can't be read, and the drawing then treats
  /// lettering as part of the picture.
  private static func words(on cover: CGImage) -> [PenDrawing.Word] {
    // Every way of looking at a cover misses some words. Widely spaced titles are found more often at
    // this size than at full size, and small print on a small cover more often enlarged.
    let side = 800
    guard let usual = redrawn(cover, side, side) else { return read(cover) }
    var copies = [usual]
    if cover.width != side { copies.append(cover) }
    // Letters on a glow or in shade are found more often without color. On the small covers of a grid
    // this adds too little for the time it takes.
    if cover.width > 400 {
      if let evened = gray(cover.width > side ? cover : usual, evened: true) { copies.append(evened) }
      if let darkest = gray(usual, evened: false) { copies.append(darkest) }
    }
    return PenDrawing.Word.agreed(copies.map(read))
  }

  private static func redrawn(_ cover: CGImage, _ width: Int, _ height: Int) -> CGImage? {
    var pixels = [UInt8](repeating: 255, count: width * height * 4)
    return bitmap(&pixels, width, height) { context in
      context.interpolationQuality = .high
      context.draw(cover, in: CGRect(x: 0, y: 0, width: width, height: height))
      return context.makeImage()
    }
  }

  private static func gray(_ cover: CGImage, evened: Bool) -> CGImage? {
    guard let color = pixels(of: cover, width: cover.width, height: cover.height) else { return nil }
    var gray = PenDrawing.gray(color, width: cover.width, height: cover.height, evened: evened)
    return bitmap(&gray, cover.width, cover.height) { $0.makeImage() }
  }

  private static func read(_ cover: CGImage) -> [PenDrawing.Word] {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = false
    try? VNImageRequestHandler(cgImage: cover).perform([request])
    return (request.results ?? []).flatMap { line -> [PenDrawing.Word] in
      guard let text = line.topCandidates(1).first else { return [] }
      return text.string.split(separator: " ").compactMap { word in
        guard let box = try? text.boundingBox(for: word.startIndex..<word.endIndex) else { return nil }
        // Vision measures from the bottom left.
        func point(_ p: CGPoint) -> SIMD2<Float> { SIMD2(Float(p.x), Float(1 - p.y)) }
        return PenDrawing.Word(
          String(word),
          topLeft: point(box.topLeft),
          topRight: point(box.topRight),
          bottomLeft: point(box.bottomLeft)
        )
      }
    }
  }

  /// Hand-coloring under the pen: the cover's hues, bled soft, at the paper's own lightness. The
  /// drawing still carries the light and dark.
  private static func washed(_ cover: CGImage) -> [UInt8]? {
    let input = CIImage(cgImage: cover)
    let extent = input.extent
    let color = CIColor(red: CGFloat(paper.x) / 255, green: CGFloat(paper.y) / 255, blue: CGFloat(paper.z) / 255)
    let result =
      input
      .clampedToExtent()
      .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: extent.width / 60])
      .cropped(to: extent)
      .applyingFilter("CIVibrance", parameters: ["inputAmount": 1])
      .applyingFilter(
        "CIColorBlendMode",
        parameters: [kCIInputBackgroundImageKey: CIImage(color: color).cropped(to: extent)]
      )
      // A saturated jacket (a yellow one) would turn neon at the paper's lightness.
      .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.7])
    guard let out = context.createCGImage(result, from: extent) else { return nil }
    return pixels(of: out, width: cover.width, height: cover.height)
  }

  private static func pixels(of image: CGImage, width: Int, height: Int) -> [UInt8]? {
    var pixels = [UInt8](repeating: 255, count: width * height * 4)
    let drawn: Void? = bitmap(&pixels, width, height) {
      $0.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    return drawn == nil ? nil : pixels
  }

  /// Runs `body` with a drawing context over the pixels: RGBX, 8 bits each.
  private static func bitmap<T>(_ pixels: inout [UInt8], _ width: Int, _ height: Int, _ body: (CGContext) -> T?) -> T? {
    pixels.withUnsafeMutableBytes { bytes in
      CGContext(
        data: bytes.baseAddress,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
      ).flatMap(body)
    }
  }
}

struct CoverImages {
  let color: UIImage
  let sketch: UIImage
}

/// Pixel size of a loaded server cover and its sketch.
enum CoverResolution: Int {
  /// Grids, shelves and rows.
  case small = 360
  /// The player, book detail and Home's Continue Listening cover, which fill a phone's width.
  case large = 1200
}

@MainActor
final class CoverStore {
  static let shared = CoverStore()
  private var artworks: [CoverSpec: UIImage] = [:]
  private var drawn: [DrawnKey: CoverImages] = [:]
  private let remote = NSCache<NSString, Entry>()
  private var loading: [String: Task<CoverImages, Never>] = [:]
  private var tints: [String: TintEntry] = [:]
  // Full-width covers have their own worker, so they don't wait for a shelf of small ones.
  private let sketches = SketchWorker()
  private let largeSketches = SketchWorker()

  private struct DrawnKey: Hashable {
    let spec: CoverSpec
    let wash: Bool
  }

  private final class Entry {
    let images: CoverImages
    init(_ images: CoverImages) { self.images = images }
  }

  init() {
    remote.totalCostLimit = 160 * 1024 * 1024
  }

  func cachedImages(for spec: CoverSpec, wash: Bool = false) -> CoverImages? {
    drawn[DrawnKey(spec: spec, wash: wash)]
  }

  func images(for spec: CoverSpec, wash: Bool = false) async -> CoverImages {
    let key = DrawnKey(spec: spec, wash: wash)
    if let hit = drawn[key] { return hit }
    let color = color(for: spec)
    let sketch = await sketches.sketch(color, key: Self.key("\(spec)", 600, wash), wash: wash) ?? color
    let images = CoverImages(color: color, sketch: sketch)
    drawn[key] = images
    return images
  }

  /// The drawn cover for a book without one, before any sketch.
  func color(for spec: CoverSpec) -> UIImage {
    if let hit = artworks[spec] { return hit }
    let renderer = ImageRenderer(content: CoverArtwork(spec: spec).frame(width: 300, height: 300))
    renderer.scale = 2
    let image = renderer.uiImage ?? UIImage()
    artworks[spec] = image
    return image
  }

  func cachedImages(for url: URL, resolution: CoverResolution, wash: Bool = false) -> CoverImages? {
    remote.object(forKey: Self.key(url.absoluteString, resolution.rawValue, wash) as NSString)?.images
  }

  /// A server cover, squared. A stand-in is its smaller copy, enlarged.
  typealias Loaded = (image: UIImage, isStandIn: Bool)

  /// The server cover without a sketch. Nil when it can't be loaded.
  func color(for url: URL, resolution: CoverResolution) async -> Loaded? {
    await Self.loadSquare(url, side: resolution.rawValue)
  }

  /// A loaded server cover and its sketch.
  func images(
    for url: URL,
    _ cover: Loaded,
    resolution: CoverResolution,
    wash: Bool = false
  ) async -> CoverImages {
    let key = Self.key(url.absoluteString, resolution.rawValue, wash)
    if let hit = remote.object(forKey: key as NSString) { return hit.images }
    if let running = loading[key] { return await running.value }
    let sketches = resolution == .large ? largeSketches : sketches
    let task = Task<CoverImages, Never> {
      let sketch = await sketches.sketch(cover.image, key: key, wash: wash, keep: !cover.isStandIn) ?? cover.image
      return CoverImages(color: cover.image, sketch: sketch)
    }
    loading[key] = task
    let result = await task.value
    loading[key] = nil
    // The real cover is tried again the next time this one is shown.
    if !cover.isStandIn {
      let side = resolution.rawValue
      remote.setObject(Entry(result), forKey: key as NSString, cost: side * side * 8)
    }
    return result
  }

  /// A pale surface color from the cover's strongest color (a dark one in Dark Mode), or nil for a
  /// cover with no real color in it.
  func tint(for book: SirenBook) async -> UIColor? {
    await strongest(for: book).map(Self.surface)
  }

  /// A deep color from the cover's strongest color that white text reads on, or nil for a cover
  /// with no real color in it.
  func band(for book: SirenBook) async -> UIColor? {
    await strongest(for: book).map(Self.band)
  }

  private func strongest(for book: SirenBook) async -> CoverColor? {
    let key = book.coverURL?.absoluteString ?? "\(book.cover.hashValue)"
    if let hit = tints[key] { return hit.color }
    let image: UIImage? =
      if let url = book.coverURL {
        await Self.loadSquare(url, side: CoverResolution.small.rawValue)?.image
      } else {
        color(for: book.cover)
      }
    // A cover that didn't load is tried again next time; a gray one stays untinted.
    guard let image else { return nil }
    let color = Self.strongestColor(image)
    tints[key] = TintEntry(color: color)
    return color
  }

  typealias CoverColor = (hue: CGFloat, saturation: CGFloat)

  private struct TintEntry { let color: CoverColor? }

  /// The average of the cover's most saturated, brightest pixels: its color, not its muddy average.
  nonisolated private static func strongestColor(_ image: UIImage) -> (hue: CGFloat, saturation: CGFloat)? {
    guard let cg = image.cgImage else { return nil }
    let side = 16
    var pixels = [UInt8](repeating: 0, count: side * side * 4)
    guard
      let context = CGContext(
        data: &pixels,
        width: side,
        height: side,
        bitsPerComponent: 8,
        bytesPerRow: side * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      )
    else { return nil }
    context.interpolationQuality = .medium
    context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
    var samples: [(score: CGFloat, color: UIColor)] = []
    for i in stride(from: 0, to: pixels.count, by: 4) {
      let color = UIColor(
        red: CGFloat(pixels[i]) / 255,
        green: CGFloat(pixels[i + 1]) / 255,
        blue: CGFloat(pixels[i + 2]) / 255,
        alpha: 1
      )
      var hue: CGFloat = 0
      var saturation: CGFloat = 0
      var brightness: CGFloat = 0
      color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
      samples.append((saturation * (0.3 + 0.7 * brightness), color))
    }
    let top = samples.sorted { $0.score > $1.score }.prefix(samples.count / 5)
    var red: CGFloat = 0
    var green: CGFloat = 0
    var blue: CGFloat = 0
    for sample in top {
      var r: CGFloat = 0
      var g: CGFloat = 0
      var b: CGFloat = 0
      sample.color.getRed(&r, green: &g, blue: &b, alpha: nil)
      red += r
      green += g
      blue += b
    }
    let count = CGFloat(max(top.count, 1))
    var hue: CGFloat = 0
    var saturation: CGFloat = 0
    UIColor(red: red / count, green: green / count, blue: blue / count, alpha: 1)
      .getHue(&hue, saturation: &saturation, brightness: nil, alpha: nil)
    return saturation < 0.18 ? nil : (hue, saturation)
  }

  nonisolated private static func surface(_ strongest: (hue: CGFloat, saturation: CGFloat)) -> UIColor {
    UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(hue: strongest.hue, saturation: min(0.45, strongest.saturation * 0.6), brightness: 0.24, alpha: 1)
        : UIColor(
          hue: strongest.hue,
          saturation: min(0.16, max(0.08, strongest.saturation * 0.25)),
          brightness: 0.97,
          alpha: 1
        )
    }
  }

  nonisolated private static func band(_ strongest: CoverColor) -> UIColor {
    UIColor { traits in
      UIColor(
        hue: strongest.hue,
        saturation: min(0.7, max(0.3, strongest.saturation * 0.9)),
        brightness: traits.userInterfaceStyle == .dark ? 0.3 : 0.36,
        alpha: 1
      )
    }
  }

  private static func key(_ cover: String, _ side: Int, _ wash: Bool) -> String {
    // "p4": pen drawing with solid lettering; sketches cached under older keys are never read again.
    "\(side)p4\(wash ? "w6" : ""):\(cover)"
  }

  /// The cover at a size, or its smaller copy as a stand-in when that can't be loaded.
  nonisolated private static func loadSquare(_ url: URL, side: Int) async -> Loaded? {
    func load(_ url: URL) async -> UIImage? {
      let request = ImageRequest(
        url: url,
        processors: [ImageProcessors.Anonymous(id: "siren-square-\(side)") { $0.sirenSquared(side: CGFloat(side)) }]
      )
      return try? await ImagePipeline.shared.image(for: request)
    }
    guard side > CoverResolution.small.rawValue, let large = sized(url, side) else {
      return await load(url).map { ($0, false) }
    }
    if let image = await load(large) { return (image, false) }
    // Offline, the smaller copy may still be cached.
    return await load(url).map { ($0, true) }
  }

  /// Audiobookshelf sends a 400 px cover unless it's asked for a width.
  nonisolated private static func sized(_ url: URL, _ side: Int) -> URL? {
    guard !url.isFileURL, url.path.contains("/api/items/"), url.path.hasSuffix("/cover"),
      let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
      !(parts.queryItems ?? []).contains(where: { $0.name == "raw" || $0.name == "width" })
    else { return nil }
    return url.appending(queryItems: [URLQueryItem(name: "width", value: "\(side)")])
  }
}

/// Makes sketches one at a time, off the main thread, and keeps them on disk between launches. The
/// newest request goes first, so covers on screen don't wait for ones scrolled past.
actor SketchWorker {
  private lazy var directory: URL? = {
    guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
    // Sketches in the old style, which nothing reads anymore.
    try? FileManager.default.removeItem(at: caches.appendingPathComponent("SirenSketches", isDirectory: true))
    let url = caches.appendingPathComponent("SirenDrawings", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }()

  private var isDrawing = false
  private var waiting: [CheckedContinuation<Void, Never>] = []

  /// The sketch saved under this key, or a new one, saved unless `keep` is false.
  func sketch(_ image: UIImage, key: String, wash: Bool, keep: Bool = true) async -> UIImage? {
    let file = directory?.appendingPathComponent(Self.fileName(key))
    func saved() -> UIImage? {
      file.flatMap { try? Data(contentsOf: $0) }.flatMap(UIImage.init(data:))
    }
    if let sketch = saved() { return sketch }
    if isDrawing {
      await withCheckedContinuation { waiting.append($0) }
    }
    isDrawing = true
    defer {
      if let next = waiting.popLast() { next.resume() } else { isDrawing = false }
    }
    // Lets a cover that's already on disk go ahead of the next drawing.
    await Task.yield()
    // Another view may have asked for the same one.
    if let sketch = saved() { return sketch }
    guard let sketch = SketchFilter.sketch(image, wash: wash) else { return nil }
    if keep, let file, let data = sketch.jpegData(compressionQuality: 0.75) {
      try? data.write(to: file, options: .atomic)
    }
    return sketch
  }

  private static func fileName(_ key: String) -> String {
    SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined() + ".jpg"
  }
}

extension UIImage {
  /// Square at `side` pixels. Near-square covers are cropped; others sit on a soft blur of themselves.
  nonisolated fileprivate func sirenSquared(side: CGFloat) -> UIImage {
    let target = CGSize(width: side, height: side)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let ratio = size.width / max(size.height, 1)
    return UIGraphicsImageRenderer(size: target, format: format).image { context in
      if (0.9...1.1).contains(ratio) {
        draw(in: Self.fill(size, in: target))
        return
      }
      // A 12 px copy scaled up makes the backdrop blur.
      let tiny = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 12), format: format).image { _ in
        draw(in: Self.fill(size, in: CGSize(width: 12, height: 12)))
      }
      context.cgContext.interpolationQuality = .high
      tiny.draw(in: CGRect(origin: .zero, size: target))
      let scale = min(side / size.width, side / size.height)
      let fitted = CGSize(width: size.width * scale, height: size.height * scale)
      draw(
        in: CGRect(
          x: (side - fitted.width) / 2,
          y: (side - fitted.height) / 2,
          width: fitted.width,
          height: fitted.height
        )
      )
    }
  }

  nonisolated private static func fill(_ size: CGSize, in target: CGSize) -> CGRect {
    let scale = max(target.width / size.width, target.height / size.height)
    let filled = CGSize(width: size.width * scale, height: size.height * scale)
    return CGRect(
      x: (target.width - filled.width) / 2,
      y: (target.height - filled.height) / 2,
      width: filled.width,
      height: filled.height
    )
  }
}

/// The left part of the cover is inked in up to `progress`; the rest is the pen drawing.
struct BrushedRevealMask: Shape {
  var progress: Double
  var seed: Int

  func path(in rect: CGRect) -> Path {
    var path = Path()
    guard progress > 0 else { return path }
    guard progress < 1 else { return Path(rect) }
    let baseX = rect.minX + rect.width * progress
    let amp = rect.width * 0.018
    let steps = 90
    var generator = SeededRandom(seed: UInt64(truncatingIfNeeded: seed))
    path.move(to: CGPoint(x: rect.minX, y: rect.minY))
    for i in 0...steps {
      let t = Double(i) / Double(steps)
      let y = rect.minY + rect.height * t
      let wave = sin(t * 9 + Double(seed % 7)) * 0.6 + sin(t * 23 + Double(seed % 5)) * 0.3
      let bristle = generator.next() * 0.9 - 0.45
      path.addLine(to: CGPoint(x: baseX + amp * (wave + bristle), y: y))
    }
    path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
    path.closeSubpath()
    return path
  }
}

struct SeededRandom {
  private var state: UInt64
  init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
  mutating func next() -> Double {
    state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
    return Double((state >> 33) % 10_000) / 10_000
  }
}

extension String {
  var sirenSeed: Int {
    unicodeScalars.reduce(5381) { ($0 &* 33 &+ Int($1.value)) & 0x7FFF_FFFF }
  }
}

/// A book's cover with its listening progress inked in.
struct RevealCover: View {
  let book: SirenBook
  var progress: Double?
  var showTicks = false
  var cornerRadius: CGFloat = SirenTheme.coverRadius
  var shadow = true
  var resolution: CoverResolution = .small
  /// A color wash under the sketch; nil follows the setting.
  var wash: Bool?

  @State private var loaded: (cover: String, wash: Bool, images: CoverImages)?
  /// The cover on its own, shown while its sketch is drawn.
  @State private var color: (cover: String, image: UIImage)?
  @AppStorage(SirenSettings.coverReveal) private var revealsProgress = true
  @AppStorage(SirenSettings.coverWash) private var washSetting = false

  private var washes: Bool { wash ?? washSetting }
  /// Which cover this is: the server's, or the drawn one for a book without.
  private var cover: String { book.coverURL?.absoluteString ?? "\(book.cover)" }

  var body: some View {
    // With the reveal off, covers are just covers.
    let p = revealsProgress ? progress ?? book.progress : 1
    Color.clear
      .aspectRatio(1, contentMode: .fit)
      .overlay {
        if let images {
          Image(uiImage: images.sketch).resizable()
          inked(images.color, p)
        } else {
          SirenTheme.paper
          if let color, color.cover == cover {
            Image(uiImage: color.image).resizable().saturation(0).opacity(0.3)
            inked(color.image, p)
          }
        }
        if showTicks {
          ChapterTicks(starts: book.chapterStarts, current: book.currentChapter, progress: p)
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
          .strokeBorder(.black.opacity(0.08), lineWidth: 0.5)
      }
      .shadow(color: .black.opacity(shadow ? 0.18 : 0), radius: 4, y: 2)
      .task(id: "\(washes)|\(p < 1)|\(cover)") { await load(sketched: p < 1) }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("\(book.title) cover, \(Int((p * 100).rounded())) percent listened")
  }

  private func inked(_ image: UIImage, _ progress: Double) -> some View {
    Image(uiImage: image).resizable()
      .mask(BrushedRevealMask(progress: progress, seed: book.id.sirenSeed))
  }

  private var images: CoverImages? {
    if let loaded, loaded.cover == cover, loaded.wash == washes { return loaded.images }
    return cached(washes)
  }

  private func cached(_ wash: Bool) -> CoverImages? {
    guard let url = book.coverURL else { return CoverStore.shared.cachedImages(for: book.cover, wash: wash) }
    return CoverStore.shared.cachedImages(for: url, resolution: resolution, wash: wash)
  }

  /// Loads the cover and, unless it's shown in full color, its sketch.
  private func load(sketched: Bool) async {
    let wash = washes
    let cover = cover
    // Another view may have loaded this cover since `body` last ran, so show it now.
    var images = cached(wash)
    if images == nil {
      var found: CoverStore.Loaded?
      if let url = book.coverURL { found = await CoverStore.shared.color(for: url, resolution: resolution) }
      guard !Task.isCancelled else { return }
      color = (cover, found?.image ?? CoverStore.shared.color(for: book.cover))
      guard sketched else { return }
      if let found, let url = book.coverURL {
        images = await CoverStore.shared.images(for: url, found, resolution: resolution, wash: wash)
      } else {
        images = await CoverStore.shared.images(for: book.cover, wash: wash)
      }
    }
    guard !Task.isCancelled, let images else { return }
    loaded = (cover, wash, images)
  }
}

struct ChapterTicks: View {
  let starts: [Double]
  let current: Int
  let progress: Double

  var body: some View {
    Canvas { ctx, size in
      for (i, start) in starts.enumerated() where i > 0 {
        let x = size.width * start
        let isCurrent = i + 1 == current
        let height: CGFloat = isCurrent ? 14 : 7
        let rect = CGRect(x: x - 0.5, y: size.height - height - 4, width: isCurrent ? 2 : 1, height: height)
        let heard = start <= progress
        ctx.fill(
          Path(rect),
          with: .color(heard ? .white.opacity(isCurrent ? 0.95 : 0.7) : SirenTheme.graphite.opacity(0.6))
        )
      }
    }
    .allowsHitTesting(false)
  }
}
