import Accelerate
import Foundation
import simd

/// A pen-and-ink drawing of a cover: how much ink each pixel gets, 0 (paper) to 1.
///
/// The words on the cover are drawn as solid lettering. The picture behind them is drawn on its own,
/// with lines along its edges and hatching where it's dark.
public struct PenDrawing {
  /// A word on the cover: its corners, 0 to 1 from the top left.
  public struct Word {
    var topLeft: SIMD2<Float>
    var topRight: SIMD2<Float>
    var bottomLeft: SIMD2<Float>
    var text: String

    public init(_ text: String, topLeft: SIMD2<Float>, topRight: SIMD2<Float>, bottomLeft: SIMD2<Float>) {
      self.text = text
      self.topLeft = topLeft
      self.topRight = topRight
      self.bottomLeft = bottomLeft
    }

    /// Whether the middle of another word falls on this one.
    public func overlaps(_ other: Word) -> Bool {
      let across = topRight - topLeft
      let down = bottomLeft - topLeft
      let gap = (other.topRight + other.bottomLeft) / 2 - topLeft
      let det = across.x * down.y - across.y * down.x
      let x = (gap.x * down.y - gap.y * down.x) / det
      let y = (across.x * gap.y - across.y * gap.x) / det
      return x > 0 && x < 1 && y > 0 && y < 1
    }
  }

  /// One value per pixel, row by row. All zero when the cover is 16 px or less on a side or `pixels` is short.
  public private(set) var ink: [Float]

  /// `pixels` is RGBX, 8 bits each, `width * 4` bytes per row.
  /// `words` are the cover's text, to be drawn as lettering; without them it's all drawn as picture.
  public init(pixels: [UInt8], width: Int, height: Int, words: [Word] = []) {
    let count = width * height
    // Too small to draw: the drawing is made partly at half size.
    guard width > 16, height > 16, pixels.count >= count * 4 else {
      ink = [Float](repeating: 0, count: max(0, count))
      return
    }
    // Sizes are set for a 960 px cover.
    let r = Float(width) / 960
    var gray = Self.gray(pixels, count: count)

    let letters = Self.letters(pixels, width, height, words: words)
    if let letters { gray = Self.without(letters.clear, gray, width, height, sigma: 9 * r) }

    // Which way the edges run, found at half size and smoothed so that neighboring strokes agree.
    let half = (width: width / 2, height: height / 2)
    let halfGray = Self.scale(gray, width, height, to: half.width, half.height)
    let flow = Flow(
      Self.blur(halfGray, half.width, half.height, sigma: 0.6 * r),
      half.width,
      half.height,
      sigma: 1.6 * r
    )

    // Lines: how much darker each pixel is than its surroundings, measured across the edge and
    // averaged along it. The second pass is wider and finds soft edges. Quiet parts of the cover
    // get stronger lines, so a dim figure is drawn as clearly as a bright one.
    let lines = Self.lines(
      gray,
      flow,
      step: 2,
      width,
      height,
      sigma: max(0.7, r),
      length: max(1.2, 3 * r),
      quiet: 16 * r,
      floor: 0.014
    )
    let softLines = Self.scale(
      Self.lines(
        Self.blur(halfGray, half.width, half.height, sigma: 0.7 * r),
        flow,
        step: 1,
        half.width,
        half.height,
        sigma: max(0.7, 1.05 * r),
        length: max(1, 2 * r),
        quiet: 8 * r,
        floor: 0.02
      ),
      half.width,
      half.height,
      to: width,
      height
    )

    let near = Self.blur(gray, width, height, sigma: 11 * r)
    let fine = Self.blur(gray, width, height, sigma: 0.55 * r)
    let broad = Self.blur(gray, width, height, sigma: 2.2 * r)

    // The cover's own range, so a dark cover isn't hatched all over.
    let sorted = stride(from: 0, to: count, by: max(1, count / 4000)).map { 1 - gray[$0] }.sorted()
    let low = min(0.62, max(0.4, sorted[sorted.count * 35 / 100]))
    let high = max(low + 0.3, sorted[sorted.count * 97 / 100])

    // The distance between hatching strokes. A small cover gets fewer of them.
    let period = Float(width) / (105 * powf(Float(width) / 1200, 0.4))
    let soft = 1 / period
    ink = Self.rows(width, height) { y, out in
      for x in 0..<width {
        let i = y * width + x
        let line = max(Self.step(0.12, 0.42, lines[i]), Self.step(0.14, 0.5, softLines[i]) * 0.85)
        let depth = Self.step(low, high, 1 - broad[i]) * 0.32 + max(0, near[i] - fine[i] - 0.03) * 2.4
        let solid = Self.step(0.62, 0.86, depth)
        // Strokes thicken with depth, and are crossed where it's deepest.
        let fx = Float(x) / period
        let fy = Float(y) / period
        let wobble = sinf(fx * 0.9 + fy * 0.35) * 0.09 + sinf(fy * 0.23) * 0.12
        let a = Self.wave(fx * 0.743 + fy * 0.669 + wobble)
        let first = Self.step(-soft, soft, depth * 1.05 - a - soft)
        let b = Self.wave((fx * 0.777 - fy * 0.629) * 0.93 + wobble)
        let second = Self.step(-soft, soft, (depth - 0.4) * 1.3 - b)
        // The paper's grain: the same strokes, hairline and faint.
        let grain = max(0, 1 - a / (2 * soft)) * 0.1
        let picture = max(max(line, solid), max(max(first, second) * 0.8, grain))
        if let letters {
          out[i] = max(letters.ink[i], picture * (1 - letters.clear[i]))
        } else {
          out[i] = picture
        }
      }
    }
  }

  // MARK: Lettering

  /// The words' letters in solid ink, whatever their color, and the space to leave clear around them.
  private static func letters(
    _ pixels: [UInt8],
    _ width: Int,
    _ height: Int,
    words: [Word]
  ) -> (ink: [Float], clear: [Float])? {
    let found = Lettering.find(words, in: pixels, width, height)
    guard !found.isEmpty else { return nil }
    let r = Float(width) / 960
    var ink = [Float](repeating: 0, count: width * height)
    var plate = ink
    var large = ink
    for lettering in found where lettering.amount.contains(where: { $0 > 0.5 }) {
      let box = lettering.box
      // Small print gets a clear strip, since hatching between tiny letters makes them unreadable.
      let small = 1 - step(26 * r, 60 * r, box.tall)
      for y in 0..<box.rows {
        for x in 0..<box.columns {
          let i = (y + box.minY) * width + x + box.minX
          let amount = lettering.amount[y * box.columns + x]
          ink[i] = max(ink[i], amount)
          large[i] = max(large[i], amount * (1 - small))
          if small > 0, box.zone(x, y) > 0 { plate[i] = max(plate[i], small) }
        }
      }
    }
    var clear = blur(ink, width, height, sigma: 2.4 * r)
    let wide = blur(large, width, height, sigma: 5.5 * r)
    plate = blur(plate, width, height, sigma: 2.5 * r)
    for i in 0..<clear.count { clear[i] = max(max(step(0.02, 0.10, clear[i]), step(0.02, 0.09, wide[i])), plate[i]) }
    return (ink, clear)
  }

  /// The image with the masked parts filled in from what's around them.
  private static func without(_ mask: [Float], _ image: [Float], _ width: Int, _ height: Int, sigma: Float) -> [Float] {
    let keep = mask.map { 1 - $0 }
    let kept = vDSP.multiply(image, keep)
    var result = image
    let a = blur(kept, width, height, sigma: sigma)
    let b = blur(keep, width, height, sigma: sigma)
    let c = blur(kept, width, height, sigma: sigma * 5)
    let d = blur(keep, width, height, sigma: sigma * 5)
    for i in 0..<result.count where mask[i] > 0 {
      let far = c[i] / max(d[i], 0.001)
      let close = (a[i] + far * 0.05) / (b[i] + 0.05)
      result[i] = image[i] * keep[i] + close * mask[i]
    }
    return result
  }

  // MARK: Image steps

  @inline(__always) static func step(_ low: Float, _ high: Float, _ x: Float) -> Float {
    let t = min(1, max(0, (x - low) / (high - low)))
    return t * t * (3 - 2 * t)
  }

  /// A triangle wave from 0 to 1.
  @inline(__always) private static func wave(_ x: Float) -> Float {
    abs((x - x.rounded(.down)) * 2 - 1)
  }

  /// Lightness, with part of the cover's main color contrast added: red lettering on green of the
  /// same lightness would otherwise vanish.
  private static func gray(_ pixels: [UInt8], count: Int) -> [Float] {
    var luma = [Float](repeating: 0, count: count)
    var cb = luma
    var cr = luma
    for i in 0..<count {
      let red = Float(pixels[i * 4]) / 255
      let green = Float(pixels[i * 4 + 1]) / 255
      let blue = Float(pixels[i * 4 + 2]) / 255
      let y = 0.299 * red + 0.587 * green + 0.114 * blue
      luma[i] = y
      cb[i] = (blue - y) * 0.564
      cr[i] = (red - y) * 0.713
    }
    let meanB = vDSP.mean(cb)
    let meanR = vDSP.mean(cr)
    var bb: Float = 0
    var rr: Float = 0
    var br: Float = 0
    var by: Float = 0
    var ry: Float = 0
    let meanY = vDSP.mean(luma)
    for i in stride(from: 0, to: count, by: 7) {
      let b = cb[i] - meanB
      let r = cr[i] - meanR
      let y = luma[i] - meanY
      bb += b * b; rr += r * r; br += b * r; by += b * y; ry += r * y
    }
    let angle = 0.5 * atan2f(2 * br, bb - rr)
    var ax = cosf(angle)
    var ay = sinf(angle)
    if ax * by + ay * ry < 0 { ax = -ax; ay = -ay }
    for i in 0..<count {
      luma[i] = min(1, max(0, luma[i] + 0.45 * (ax * (cb[i] - meanB) + ay * (cr[i] - meanR))))
    }
    return luma
  }

  static func blur(_ image: [Float], _ width: Int, _ height: Int, sigma: Float) -> [Float] {
    guard sigma > 0.3 else { return image }
    // A wide blur runs on a smaller copy.
    if sigma > 6 {
      let factor = max(2, Int(sigma / 3))
      let w = max(8, width / factor)
      let h = max(8, height / factor)
      let small = scale(image, width, height, to: w, h)
      return scale(blur(small, w, h, sigma: sigma / Float(factor)), w, h, to: width, height)
    }
    let radius = Int((sigma * 3).rounded(.up))
    var kernel = (-radius...radius).map { expf(-Float($0 * $0) / (2 * sigma * sigma)) }
    let sum = kernel.reduce(0, +)
    kernel = kernel.map { $0 / sum }
    var source = image
    var middle = image
    var result = image
    source.withUnsafeMutableBufferPointer { s in
      middle.withUnsafeMutableBufferPointer { m in
        result.withUnsafeMutableBufferPointer { d in
          var sb = vImage_Buffer(
            data: s.baseAddress,
            height: vImagePixelCount(height),
            width: vImagePixelCount(width),
            rowBytes: width * 4
          )
          var mb = vImage_Buffer(
            data: m.baseAddress,
            height: vImagePixelCount(height),
            width: vImagePixelCount(width),
            rowBytes: width * 4
          )
          var db = vImage_Buffer(
            data: d.baseAddress,
            height: vImagePixelCount(height),
            width: vImagePixelCount(width),
            rowBytes: width * 4
          )
          vImageConvolve_PlanarF(
            &sb,
            &mb,
            nil,
            0,
            0,
            kernel,
            1,
            UInt32(kernel.count),
            0,
            vImage_Flags(kvImageEdgeExtend)
          )
          vImageConvolve_PlanarF(
            &mb,
            &db,
            nil,
            0,
            0,
            kernel,
            UInt32(kernel.count),
            1,
            0,
            vImage_Flags(kvImageEdgeExtend)
          )
        }
      }
    }
    return result
  }

  private static func scale(_ image: [Float], _ width: Int, _ height: Int, to w: Int, _ h: Int) -> [Float] {
    var source = image
    var result = [Float](repeating: 0, count: w * h)
    source.withUnsafeMutableBufferPointer { s in
      result.withUnsafeMutableBufferPointer { d in
        var sb = vImage_Buffer(
          data: s.baseAddress,
          height: vImagePixelCount(height),
          width: vImagePixelCount(width),
          rowBytes: width * 4
        )
        var db = vImage_Buffer(
          data: d.baseAddress,
          height: vImagePixelCount(h),
          width: vImagePixelCount(w),
          rowBytes: w * 4
        )
        vImageScale_PlanarF(&sb, &db, nil, vImage_Flags(kvImageEdgeExtend))
      }
    }
    return result
  }

  /// The unit direction along the edge at each pixel, from the smoothed structure tensor.
  private struct Flow {
    private(set) var x: [Float]
    private(set) var y: [Float]
    private let width: Int, height: Int

    init(_ g: [Float], _ width: Int, _ height: Int, sigma: Float) {
      self.width = width
      self.height = height
      let count = width * height
      var xx = [Float](repeating: 0, count: count)
      var yy = xx
      var xy = xx
      for y in 0..<height {
        let up = max(0, y - 1) * width
        let here = y * width
        let down = min(height - 1, y + 1) * width
        for x in 0..<width {
          let l = max(0, x - 1)
          let r = min(width - 1, x + 1)
          let gx = g[up + r] - g[up + l] + 2 * (g[here + r] - g[here + l]) + g[down + r] - g[down + l]
          let gy = g[down + l] - g[up + l] + 2 * (g[down + x] - g[up + x]) + g[down + r] - g[up + r]
          xx[here + x] = gx * gx
          yy[here + x] = gy * gy
          xy[here + x] = gx * gy
        }
      }
      xx = PenDrawing.blur(xx, width, height, sigma: sigma)
      yy = PenDrawing.blur(yy, width, height, sigma: sigma)
      xy = PenDrawing.blur(xy, width, height, sigma: sigma)
      x = xx
      y = xx
      for i in 0..<count {
        let angle = 0.5 * atan2f(2 * xy[i], xx[i] - yy[i]) + .pi / 2
        x[i] = cosf(angle)
        y[i] = sinf(angle)
      }
    }

    /// Where a pixel of an image `step` times this one's size falls.
    @inline(__always) func index(_ px: Int, _ py: Int, _ step: Int) -> Int {
      min(height - 1, max(0, py / step)) * width + min(width - 1, max(0, px / step))
    }
  }

  private static func lines(
    _ image: [Float],
    _ flow: Flow,
    step: Int,
    _ w: Int,
    _ h: Int,
    sigma: Float,
    length: Float,
    quiet: Float,
    floor: Float
  ) -> [Float] {
    var result = along(across(image, flow, step, w, h, sigma: sigma), flow, step, w, h, sigma: length)
    let energy = blur(vDSP.absolute(result), w, h, sigma: quiet)
    for i in result.indices { result[i] *= 0.26 / (energy[i] + floor) }
    return result
  }

  @inline(__always) private static func sample(
    _ p: UnsafePointer<Float>,
    _ x: Float,
    _ y: Float,
    _ w: Int,
    _ h: Int
  ) -> Float {
    let cx = min(Float(w) - 1.001, max(0, x))
    let cy = min(Float(h) - 1.001, max(0, y))
    let ix = Int(cx)
    let iy = Int(cy)
    let fx = cx - Float(ix)
    let fy = cy - Float(iy)
    let q = p + iy * w + ix
    return (q[0] * (1 - fx) + q[1] * fx) * (1 - fy) + (q[w] * (1 - fx) + q[w + 1] * fx) * fy
  }

  /// How much darker each pixel is than its surroundings, across the edge only.
  private static func across(_ g: [Float], _ flow: Flow, _ step: Int, _ w: Int, _ h: Int, sigma: Float) -> [Float] {
    let wide = sigma * 1.6
    let radius = Int((wide * 2.5).rounded(.up))
    let near = weights(sigma, radius)
    let far = weights(wide, radius)
    let both = zip(near, far).map { $1 - $0 }
    return rows(w, h) { y, out in
      g.withUnsafeBufferPointer { g in
        for x in 0..<w {
          let i = y * w + x
          let f = flow.index(x, y, step)
          let nx = -flow.y[f]
          let ny = flow.x[f]
          var sum = both[radius] * g[i]
          for k in 1...radius {
            let d = Float(k)
            sum +=
              both[radius + k]
              * (sample(g.baseAddress!, Float(x) + nx * d, Float(y) + ny * d, w, h)
                + sample(g.baseAddress!, Float(x) - nx * d, Float(y) - ny * d, w, h))
          }
          out[i] = sum
        }
      }
    }
  }

  /// `image` averaged along the edges, which joins broken strokes and drops specks.
  private static func along(_ image: [Float], _ flow: Flow, _ step: Int, _ w: Int, _ h: Int, sigma: Float) -> [Float] {
    let radius = Int((sigma * 2).rounded(.up))
    let weight = weights(sigma, radius)
    return rows(w, h) { y, out in
      image.withUnsafeBufferPointer { image in
        for x in 0..<w {
          let i = y * w + x
          var sum = weight[radius] * image[i]
          for side in [Float(1), -1] {
            let f = flow.index(x, y, step)
            var px = Float(x)
            var py = Float(y)
            var dx = flow.x[f] * side
            var dy = flow.y[f] * side
            for k in 1...radius {
              px += dx; py += dy
              let j = flow.index(Int(px + 0.5), Int(py + 0.5), step)
              sum += weight[radius + k] * sample(image.baseAddress!, px, py, w, h)
              let sign: Float = flow.x[j] * dx + flow.y[j] * dy < 0 ? -1 : 1
              dx = flow.x[j] * sign; dy = flow.y[j] * sign
            }
          }
          out[i] = sum
        }
      }
    }
  }

  private static func weights(_ sigma: Float, _ radius: Int) -> [Float] {
    let raw = (-radius...radius).map { expf(-Float($0 * $0) / (2 * sigma * sigma)) }
    let sum = raw.reduce(0, +)
    return raw.map { $0 / sum }
  }

  private static func rows(_ w: Int, _ h: Int, _ body: (Int, UnsafeMutableBufferPointer<Float>) -> Void) -> [Float] {
    [Float](unsafeUninitializedCapacity: w * h) { buffer, count in
      // Each row writes only its own part of the buffer.
      nonisolated(unsafe) let out = buffer
      nonisolated(unsafe) let body = body
      DispatchQueue.concurrentPerform(iterations: h) { y in body(y, out) }
      count = w * h
    }
  }
}
