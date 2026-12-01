import CoreImage
import CryptoKit
import Nuke
import SwiftUI
import UIKit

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
      func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect {
        CGRect(x: x * s, y: y * s, width: w * s, height: h * s)
      }
      func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * s, y: y * s) }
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
      ctx.fill(Path(rect(0, 0, 100, 100)), with: .color(Color(sirenHex: background)))
      var art = ctx
      art.translateBy(x: 0, y: artOffset * s)
      func fill(_ path: Path, _ hex: UInt32) { art.fill(path, with: .color(Color(sirenHex: hex))) }

      switch spec.layout {
      case .saltRoad:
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
        art.stroke(
          dash,
          with: .color(Color(sirenHex: 0xC0522B)),
          style: StrokeStyle(lineWidth: 0.8 * s, dash: [2.4 * s, 2.4 * s])
        )

      case .sunSea:
        fill(Path(rect(0, 0, 100, 100)), p.sky)
        fill(Path(ellipseIn: rect(30, 40, 40, 40)), p.sun)
        fill(Path(rect(0, 62, 100, 38)), p.mid)
        for i in 0..<5 { fill(Path(rect(18 + Double(i) * 3, 68 + Double(i) * 6, 64 - Double(i) * 6, 1.6)), p.sun) }

      case .mountains:
        fill(Path(rect(0, 0, 100, 100)), p.sky)
        fill(Path(ellipseIn: rect(62, 34, 16, 16)), p.sun)
        var back = Path()
        back.addLines([pt(0, 78), pt(28, 46), pt(46, 66), pt(68, 40), pt(100, 74), pt(100, 100), pt(0, 100)])
        fill(back, p.mid)
        var front = Path()
        front.addLines([pt(0, 88), pt(22, 70), pt(40, 84), pt(62, 64), pt(100, 90), pt(100, 100), pt(0, 100)])
        fill(front, p.deep)

      case .tree:
        fill(Path(rect(0, 0, 100, 100)), p.sky)
        fill(Path(rect(0, 82, 100, 18)), p.deep)
        fill(Path(rect(47, 58, 6, 26)), p.deep)
        fill(Path(ellipseIn: rect(26, 34, 48, 36)), p.mid)
        for c in [(36.0, 46.0), (52, 40), (60, 54), (44, 58), (30, 54)] {
          fill(Path(ellipseIn: rect(c.0, c.1, 5, 5)), p.sun)
        }

      case .moonHills:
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

      case .tower:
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
        art.fill(beam, with: .color(Color(sirenHex: p.sun).opacity(0.45)))

      case .ship:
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

      case .waves:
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

/// Graphite pencil sketch of any cover image, made on the device with Core Image and Core Graphics.
/// Every layer sits on opaque paper, so the sketch looks the same on light and dark screens. With
/// `wash`, the paper carries a faint wash of the cover's own colors.
enum SketchFilter {
  private static let context = CIContext(options: [.cacheIntermediates: false])
  static let paperColor = CIColor(red: 236 / 255, green: 234 / 255, blue: 228 / 255)
  private static let graphite = CIColor(red: 0.16, green: 0.165, blue: 0.18)

  static func sketch(_ image: UIImage, wash: Bool = false) -> UIImage? {
    guard let cg = image.cgImage else { return nil }
    let input = CIImage(cgImage: cg)
    let extent = input.extent
    let size = extent.size
    let plainPaper = CIImage(color: paperColor).cropped(to: extent)
    // The wash is hand-coloring under the pencil: the cover's hues, bled soft, at the paper's own
    // lightness. The drawing still carries the light and dark.
    var paper =
      wash
      ? input
        .clampedToExtent()
        .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: size.width / 60])
        .cropped(to: extent)
        .applyingFilter("CIVibrance", parameters: ["inputAmount": 1])
        .applyingFilter("CIColorBlendMode", parameters: [kCIInputBackgroundImageKey: plainPaper])
        // A saturated jacket (a yellow one) would turn neon at the paper's lightness.
        .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.7])
      : plainPaper
    // A light, even hatch over the whole sheet: the paper's grain, not the cover's shading.
    let grain = CIImage(cgImage: hatchTexture(size: size, angle: .pi * 48 / 180, spacing: size.width / 40, seed: 5))
    paper = grain.composited(over: paper)

    // Lines: the Laplacian of the gray cover, found at half size (so a line is a soft two pixels)
    // on perceptual gray, the way a pen follows what the eye sees as an edge. Blur and gain scale
    // with the size, so the large cover draws like the small one.
    let scale: CGFloat = 0.5
    let r = size.width * scale / 180
    let work = CGRect(x: 0, y: 0, width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    let gray =
      input
      .clampedToExtent()
      .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
      .cropped(to: work)
      .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
      .applyingFilter("CILinearToSRGBToneCurve")
      .clampedToExtent()
      .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 0.7 * r])
    // A sharpen kernel sums to one, so alpha stays whole; minus the image, it's the Laplacian.
    let sharpened = gray.applyingFilter(
      "CIConvolution3X3",
      parameters: ["inputWeights": CIVector(values: [-1, -1, -1, -1, 9, -1, -1, -1, -1], count: 9), "inputBias": 0]
    )
    let gain = 4.4 * r * r
    let lines =
      gray
      .applyingFilter("CISubtractBlendMode", parameters: [kCIInputBackgroundImageKey: sharpened])
      .cropped(to: work)
      .applyingFilter(
        "CIColorMatrix",
        parameters: [
          "inputRVector": CIVector(x: gain, y: 0, z: 0, w: 0),
          "inputGVector": CIVector(x: 0, y: gain, z: 0, w: 0),
          "inputBVector": CIVector(x: 0, y: 0, z: gain, w: 0),
          "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
          "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        ]
      )
      .applyingFilter("CIColorClamp")
      .applyingFilter("CIMaximumComponent")
      .clampedToExtent()
      .transformed(by: CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
      .cropped(to: extent)
    let pencil = CIImage(color: graphite).cropped(to: extent)
    let result = pencil.applyingFilter(
      "CIBlendWithMask",
      parameters: [kCIInputBackgroundImageKey: paper, kCIInputMaskImageKey: lines]
    )

    guard let out = context.createCGImage(result, from: extent) else { return nil }
    return UIImage(cgImage: out, scale: image.scale, orientation: .up)
  }

  private static let textureLock = NSLock()
  nonisolated(unsafe) private static var textures: [String: CGImage] = [:]

  /// The paper's grain: long, faint pencil strokes with varied weight, spacing and pressure.
  private static func hatchTexture(size: CGSize, angle: CGFloat, spacing: CGFloat, seed: UInt64) -> CGImage {
    let key = "\(Int(size.width))x\(Int(size.height))-\(angle)-\(seed)"
    if let hit = textureLock.withLock({ textures[key] }) { return hit }
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = false
    let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
      let cg = context.cgContext
      var rng = SeededRandom(seed: seed)
      let diagonal = hypot(size.width, size.height)
      cg.translateBy(x: size.width / 2, y: size.height / 2)
      cg.rotate(by: angle)
      cg.setLineCap(.round)
      var y = -diagonal / 2
      while y < diagonal / 2 {
        var x = -diagonal / 2
        while x < diagonal / 2 {
          let length = spacing * CGFloat(8 + rng.next() * 12)
          let drift = CGFloat(rng.next() - 0.5) * spacing * 0.35
          cg.setLineWidth(CGFloat(0.8 + rng.next() * 1.1) * size.width / 860)
          cg.setStrokeColor(
            UIColor(red: 0.33, green: 0.345, blue: 0.37, alpha: CGFloat(0.12 + rng.next() * 0.1)).cgColor
          )
          cg.move(to: CGPoint(x: x, y: y))
          cg.addLine(to: CGPoint(x: x + length, y: y + drift))
          cg.strokePath()
          x += length + spacing * CGFloat(0.3 + rng.next() * 1.4)
        }
        y += spacing * CGFloat(0.75 + rng.next() * 0.6)
      }
    }
    let cgImage = image.cgImage!
    textureLock.withLock { textures[key] = cgImage }
    return cgImage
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
  /// The player, book detail and Home's Continue Listening cover.
  case large = 960
}

@MainActor
final class CoverStore {
  static let shared = CoverStore()
  private var drawn: [DrawnKey: CoverImages] = [:]
  private let remote = NSCache<NSString, Entry>()
  private var loading: [String: Task<CoverImages?, Never>] = [:]
  private var tints: [String: TintEntry] = [:]
  private let sketches = SketchWorker()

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

  func images(for spec: CoverSpec, wash: Bool = false) -> CoverImages {
    let key = DrawnKey(spec: spec, wash: wash)
    if let hit = drawn[key] { return hit }
    let renderer = ImageRenderer(content: CoverArtwork(spec: spec).frame(width: 300, height: 300))
    renderer.scale = 2
    let color = renderer.uiImage ?? UIImage()
    let images = CoverImages(color: color, sketch: SketchFilter.sketch(color, wash: wash) ?? color)
    drawn[key] = images
    return images
  }

  func cachedImages(for url: URL, resolution: CoverResolution, wash: Bool = false) -> CoverImages? {
    remote.object(forKey: Self.key(url, resolution, wash) as NSString)?.images
  }

  /// The server cover, squared, and its sketch. Nil when the cover can't be loaded.
  func images(for url: URL, resolution: CoverResolution, wash: Bool = false) async -> CoverImages? {
    let key = Self.key(url, resolution, wash)
    if let hit = remote.object(forKey: key as NSString) { return hit.images }
    if let running = loading[key] { return await running.value }
    let sketches = sketches
    let task = Task<CoverImages?, Never> {
      guard let color = await Self.loadSquare(url, side: resolution.rawValue) else { return nil }
      let sketch = await sketches.sketch(color, key: key, wash: wash) ?? color
      return CoverImages(color: color, sketch: sketch)
    }
    loading[key] = task
    let result = await task.value
    loading[key] = nil
    if let result {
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
        await Self.loadSquare(url, side: CoverResolution.small.rawValue)
      } else {
        images(for: book.cover).color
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

  private static func key(_ url: URL, _ resolution: CoverResolution, _ wash: Bool) -> String {
    // "p2": the pen-line sketch; sketches cached under older keys are never read again.
    "\(resolution.rawValue)p2\(wash ? "w6" : ""):\(url.absoluteString)"
  }

  nonisolated private static func loadSquare(_ url: URL, side: Int) async -> UIImage? {
    let request = ImageRequest(
      url: url,
      processors: [ImageProcessors.Anonymous(id: "siren-square-\(side)") { $0.sirenSquared(side: CGFloat(side)) }]
    )
    return try? await ImagePipeline.shared.image(for: request)
  }
}

/// Makes sketches one at a time, off the main thread, and keeps them on disk between launches.
actor SketchWorker {
  private let directory: URL? = {
    guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
    let url = caches.appendingPathComponent("SirenSketches", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }()

  func sketch(_ image: UIImage, key: String, wash: Bool) -> UIImage? {
    let file = directory?.appendingPathComponent(Self.fileName(key))
    if let file, let data = try? Data(contentsOf: file), let cached = UIImage(data: data) {
      return cached
    }
    guard let sketch = SketchFilter.sketch(image, wash: wash) else { return nil }
    if let file, let data = sketch.jpegData(compressionQuality: 0.85) {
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

/// The left part of the cover is inked in up to `progress`; the rest is the pencil sketch.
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

  @State private var loaded: (url: URL, wash: Bool, images: CoverImages)?
  @AppStorage(SirenSettings.coverReveal) private var revealsProgress = true
  @AppStorage(SirenSettings.coverWash) private var washSetting = false

  private var washes: Bool { wash ?? washSetting }

  var body: some View {
    // With the reveal off, covers are just covers.
    let p = revealsProgress ? progress ?? book.progress : 1
    Color.clear
      .aspectRatio(1, contentMode: .fit)
      .overlay {
        if let images {
          Image(uiImage: images.sketch).resizable()
          Image(uiImage: images.color).resizable()
            .mask(BrushedRevealMask(progress: p, seed: book.id.sirenSeed))
        } else {
          SirenTheme.paper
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
      .task(id: "\(washes)|\(book.coverURL?.absoluteString ?? "")") { await load() }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("\(book.title) cover, \(Int((p * 100).rounded())) percent listened")
  }

  private var images: CoverImages? {
    guard let url = book.coverURL else { return CoverStore.shared.images(for: book.cover, wash: washes) }
    if let loaded, loaded.url == url, loaded.wash == washes { return loaded.images }
    return CoverStore.shared.cachedImages(for: url, resolution: resolution, wash: washes)
  }

  private func load() async {
    let wash = washes
    guard let url = book.coverURL else { return }
    // Another view may have loaded this cover since `body` last ran, so show it now.
    if let images = CoverStore.shared.cachedImages(for: url, resolution: resolution, wash: wash) {
      loaded = (url, wash, images)
      return
    }
    let images =
      await CoverStore.shared.images(for: url, resolution: resolution, wash: wash)
      ?? CoverStore.shared.images(for: book.cover, wash: wash)
    guard !Task.isCancelled else { return }
    loaded = (url, wash, images)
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
