import Foundation
import simd

/// Finds the pixels of a word's letters on a cover, whatever their color and whatever is behind them.
///
/// There's no telling beforehand whether letters are light or dark, flat or shaded, or how busy the
/// background is. So each word is split into letters and background in several ways, and the split
/// that looks most like the word that was read there wins.
struct Lettering {
  typealias Color = SIMD3<Float>

  /// How much each pixel of the box belongs to a letter, 0 to 1, `box.columns` to a row.
  let amount: [Float]
  let box: Box

  /// The letters of each word that can be told from what's behind it.
  static func find(_ words: [PenDrawing.Word], in pixels: [UInt8], _ width: Int, _ height: Int) -> [Lettering] {
    let boxes = words.compactMap { Box($0, width, height) }
    // Where the words are, so that a line close above doesn't count as this one's background.
    var taken = [UInt8](repeating: 0, count: width * height)
    for box in boxes {
      for y in 0..<box.rows {
        for x in 0..<box.columns where box.zone(x, y) == 2 { taken[(y + box.minY) * width + x + box.minX] = 1 }
      }
    }
    let image = Cover(pixels: pixels, taken: taken, width: width, height: height)
    let patches = each(boxes.count) { Patch(boxes[$0], image) }
    var splits = each(boxes.count) { patches[$0].best() }
    // Words that aren't quite clear are tried in the colors of the clear ones on their line, and
    // unclear words in the colors of any nearby.
    let clear = splits.indices.filter { splits[$0].score > 0.62 }
    splits = each(boxes.count) { i in
      let near = clear.filter { j in
        guard j != i, boxes[j].tall > 0.4 * boxes[i].tall else { return false }
        if boxes[i].sharesLine(with: boxes[j]) { return splits[i].score < 0.9 }
        return splits[i].score < 0.55 && simd_distance(boxes[j].center, boxes[i].center) < 0.45 * Float(width)
      }
      return patches[i].best(like: near.map { splits[$0].color }, over: splits[i])
    }
    splits = each(boxes.count) { patches[$0].traced(splits[$0]) }
    let found = each(boxes.count) { i -> Lettering? in
      guard splits[i].score > 0.2 else { return nil }
      // Smaller words printed on this one's color, such as a ribbon over a title.
      let over = boxes.indices.filter { j in
        splits[j].score > 0.45 && boxes[j].tall < 0.7 * boxes[i].tall
          && simd_distance(splits[j].backdrop, splits[i].color) < 0.25
      }
      return Lettering(amount: patches[i].amounts(splits[i], image, except: over.map { boxes[$0] }), box: boxes[i])
    }
    return found.compactMap { $0 }
  }

  /// Runs `body` for every index at once.
  private static func each<T>(_ count: Int, _ body: (Int) -> T) -> [T] {
    [T](unsafeUninitializedCapacity: count) { buffer, initialized in
      nonisolated(unsafe) let out = buffer.baseAddress
      nonisolated(unsafe) let body = body
      DispatchQueue.concurrentPerform(iterations: count) { i in (out! + i).initialize(to: body(i)) }
      initialized = count
    }
  }

  struct Cover {
    let pixels: [UInt8]
    let taken: [UInt8]
    let width: Int
    let height: Int

    /// Lightness and two color differences, scaled so that distances match what the eye sees.
    @inline(__always) func color(_ x: Int, _ y: Int) -> Color {
      let i = (y * width + x) * 4
      let r = Float(pixels[i]) / 255
      let g = Float(pixels[i + 1]) / 255
      let b = Float(pixels[i + 2]) / 255
      let l = 0.299 * r + 0.587 * g + 0.114 * b
      return Color(l, (b - l) * 0.75, (r - l) * 0.95)
    }
  }

  /// A word's place on the cover in pixels, with a margin around it.
  struct Box {
    let origin: SIMD2<Float>, across: SIMD2<Float>, down: SIMD2<Float>, det: Float
    let long: Float, tall: Float, marginX: Float, marginY: Float = 0.18
    let minX: Int, minY: Int, columns: Int, rows: Int
    let letters: Int
    let hasLowercase: Bool

    var center: SIMD2<Float> { origin + across * 0.5 + down * 0.5 }

    init?(_ word: PenDrawing.Word, _ width: Int, _ height: Int) {
      let scale = SIMD2<Float>(Float(width), Float(height))
      origin = word.topLeft * scale
      across = word.topRight * scale - origin
      down = word.bottomLeft * scale - origin
      long = simd_length(across)
      tall = simd_length(down)
      det = across.x * down.y - across.y * down.x
      letters = max(1, word.text.count { $0.isLetter || $0.isNumber })
      hasLowercase = word.text.contains { $0.isLowercase }
      guard long > 4, tall > 5, abs(det) > 1 else { return nil }
      marginX = tall * 0.18 / long
      var low = SIMD2<Float>(repeating: .infinity)
      var high = -low
      for x in [-marginX, 1 + marginX] {
        for y in [-marginY, 1 + marginY] {
          let p = origin + across * x + down * y
          low = simd_min(low, p)
          high = simd_max(high, p)
        }
      }
      minX = max(0, Int(low.x))
      minY = max(0, Int(low.y))
      columns = min(width - 1, Int(high.x) + 1) - minX + 1
      rows = min(height - 1, Int(high.y) + 1) - minY + 1
      guard columns > 4, rows > 4 else { return nil }
    }

    func sharesLine(with other: Box) -> Bool {
      let gap = other.center - center
      let off = abs(across.x * gap.y - across.y * gap.x) / long
      return off < 0.3 * tall && abs(other.tall - tall) < 0.3 * tall
    }

    /// Where a pixel of the box falls on the word: 0 to 1 across and down it.
    @inline(__always) func place(_ x: Int, _ y: Int) -> SIMD2<Float> {
      let p = SIMD2(Float(x + minX) + 0.5, Float(y + minY) + 0.5) - origin
      return SIMD2((p.x * down.y - p.y * down.x) / det, (across.x * p.y - across.y * p.x) / det)
    }

    /// 0 outside the box, 1 in its margin, 2 on the word.
    @inline(__always) func zone(_ x: Int, _ y: Int) -> Int {
      let p = place(x, y)
      if p.x > 0, p.x < 1, p.y > 0, p.y < 1 { return 2 }
      return p.x > -marginX && p.x < 1 + marginX && p.y > -marginY && p.y < 1 + marginY ? 1 : 0
    }
  }

  /// One way to split a word: the letters' color and the background's, which may change across it.
  struct Split {
    var letter: [Color]
    var ground: [Color]
    /// Where letters can be, if that's narrower than the whole box.
    var gate: [Float]?
    /// Where letters surely are: the insides of their strokes.
    var core: [Float]?
    /// Whether the background is so even that the letters are all there is on it.
    var isSure = false
    /// Whether it was checked stroke by stroke.
    var traced = false
    var color: Color = .zero
    var backdrop: Color = .zero
    var score: Float = 0
  }

  /// The word turned upright and at most 48 px tall, with its margin.
  struct Patch {
    let box: Box
    let tall: Int, margin: Int, columns: Int, rows: Int
    private(set) var colors: [Color] = []
    /// 0 off the cover or on another word, 1 in the margin, 2 on the word.
    private(set) var zones: [UInt8] = []

    init(_ box: Box, _ image: Cover) {
      self.box = box
      let scale = min(1, 48 / box.tall)
      tall = max(6, Int((box.tall * scale).rounded()))
      margin = max(2, Int((Float(tall) * box.marginY).rounded()))
      let long = max(4, Int((box.long * scale).rounded()))
      columns = long + 2 * margin
      rows = tall + 2 * margin
      colors.reserveCapacity(columns * rows)
      zones.reserveCapacity(columns * rows)
      // Each patch pixel averages the cover pixels it stands for.
      let reach = max(1, Int((1 / scale).rounded()))
      for y in 0..<rows {
        for x in 0..<columns {
          var sum = Color.zero
          var count: Float = 0
          var taken = false
          for j in 0..<reach {
            for i in 0..<reach {
              let u = (Float(x - margin) + (Float(i) + 0.5) / Float(reach)) / Float(long)
              let v = (Float(y - margin) + (Float(j) + 0.5) / Float(reach)) / Float(tall)
              let p = box.origin + box.across * u + box.down * v
              let px = Int(p.x)
              let py = Int(p.y)
              guard p.x >= 0, p.y >= 0, px < image.width, py < image.height else { continue }
              sum += image.color(px, py)
              count += 1
              if image.taken[py * image.width + px] == 1 { taken = true }
            }
          }
          colors.append(count > 0 ? sum / count : .zero)
          let onWord = x >= margin && x < columns - margin && y >= margin && y < rows - margin
          zones.append(count == 0 ? 0 : onWord ? 2 : taken ? 0 : 1)
        }
      }
    }

    // MARK: Splits

    func best() -> Split {
      let margins = zones.indices.filter { zones[$0] == 1 }.map { colors[$0] }
      let word = zones.indices.filter { zones[$0] == 2 }.map { colors[$0] }
      guard margins.count > 8, word.count > 20 else { return Split(letter: [], ground: []) }

      // An even background: letters are whatever is least like it.
      let ground = Self.middle(margins)
      let sorted = word.sorted { simd_distance_squared($0, ground) < simd_distance_squared($1, ground) }
      let top = sorted[(sorted.count * 93 / 100)...]
      let flat = scored(even(top.reduce(.zero, +) / Float(top.count), ground))
      let spread = margins.map { simd_distance($0, ground) }.sorted()[margins.count * 85 / 100]
      let plain = spread < 0.28 * simd_distance(flat.color, ground)
      if plain, flat.score > 0.93 { return sure(flat) }
      // Dotted letters, unless whole ones turn up in another color.
      let dotted = plain && specks(mask(flat)) > 10 * Float(box.letters)

      var masks = [mask(flat)]
      masks += grouped(margins, word)
      masks += local()
      let best = refined(masks, over: flat)
      // Letters in the background's color are the gaps between them.
      let inverted = simd_distance(best.color, ground) < simd_distance(best.backdrop, ground)
      guard plain, best.score < (dotted ? 0.6 : 0.45) || inverted else { return best }
      let whole = sure(flat)
      return whole.score < 0.45 ? best : whole
    }

    /// On an even background the plain split holds whatever the letters look like: dotted, or on two
    /// lines that were read as one.
    private func sure(_ split: Split) -> Split {
      var split = split
      let mask = mask(split)
      let cover =
        zones.indices.reduce(Float(0)) { $0 + (zones[$1] == 2 ? mask[$1] : 0) } / Float(zones.count { $0 == 2 })
      if cover > 0.03, cover < 0.8 {
        split.score = max(split.score, 0.45)
        split.isSure = true
      }
      return split
    }

    /// The split in one of the given letter colors, if it's better than the one so far.
    func best(like hints: [Color], over best: Split) -> Split {
      guard !hints.isEmpty, !best.letter.isEmpty else { return best }
      var seen: [Color] = []
      for hint in hints where !seen.contains(where: { simd_distance($0, hint) < 0.12 }) { seen.append(hint) }
      let ranges = seen.prefix(4).flatMap { hint in
        [Float(0.09), 0.15, 0.22].map { reach -> [Float] in
          colors.map { simd_distance($0, hint) < reach ? 1 : 0 }
        }
      }
      return refined(ranges, over: best)
    }

    /// The best of these, once each has been adjusted to colors that change across the word.
    private func refined(_ masks: [[Float]], over first: Split) -> Split {
      var best = first
      let masks = masks.map { mask in mask.indices.map { zones[$0] > 0 ? mask[$0] : 0 } }
      let tried = masks.map { (mask: $0, score: score($0)) }.sorted { $0.score > $1.score }
      let least = (tried.first?.score ?? 0) * 0.3
      for (start, _) in tried.prefix(4).filter({ $0.score >= least }) where best.score < 0.97 {
        var mask = start
        for turn in 0..<3 {
          guard var split = fitted(mask) else { break }
          // First only where the letters were found, then wherever their colors are.
          if turn == 0 {
            let away = distances { mask[$0] > 0.5 }
            split.gate = away.map { PenDrawing.step(1.9, 0.9, $0) }
            let inside = distances { mask[$0] <= 0.5 }
            split.core = inside.map { PenDrawing.step(1, 2, $0) }
          }
          mask = self.mask(split)
          let result = scored(split)
          if result.score > best.score { best = result }
        }
      }
      return best
    }

    private func even(_ letter: Color, _ ground: Color) -> Split {
      Split(
        letter: [Color](repeating: letter, count: colors.count),
        ground: [Color](repeating: ground, count: colors.count)
      )
    }

    /// The colors of the letters and of the background around each pixel, given which is which.
    func fitted(_ mask: [Float], letter: [Color]? = nil) -> Split? {
      var on = mask
      var off = mask
      var count: Float = 0
      var rest: Float = 0
      for i in mask.indices {
        on[i] = zones[i] == 2 && mask[i] > 0.5 ? 1 : 0
        off[i] = zones[i] > 0 && mask[i] < 0.5 ? 1 : 0
        count += on[i]
        rest += off[i]
      }
      guard count > 6, rest > 6 else { return nil }
      return Split(
        letter: letter ?? average(on, sigma: 0.7, pull: 0.1),
        ground: average(off, sigma: 0.4, pull: 0.03)
      )
    }

    /// The local average of the colors that have weight, or their overall one far from any.
    private func average(_ weight: [Float], sigma: Float, pull: Float) -> [Color] {
      var sum = Color.zero
      var total: Float = 0
      for i in weight.indices { sum += colors[i] * weight[i]; total += weight[i] }
      let overall = sum / max(total, 1)
      let sigma = Float(tall) * sigma
      let w = PenDrawing.blur(weight, columns, rows, sigma: sigma)
      let channels = (0..<3).map { c in
        PenDrawing.blur(weight.indices.map { colors[$0][c] * weight[$0] }, columns, rows, sigma: sigma)
      }
      return weight.indices.map { i in
        (Color(channels[0][i], channels[1][i], channels[2][i]) + overall * pull) / (max(0, w[i]) + pull)
      }
    }

    /// Letters as groups of colors. Letters keep to the word, so a color that also fills the margin
    /// is background, however many colors the background has.
    private func grouped(_ margins: [Color], _ word: [Color]) -> [[Float]] {
      let every = max(1, colors.count / 3000)
      let samples = stride(from: 0, to: colors.count, by: every).filter { zones[$0] > 0 }
      guard samples.count > 20 else { return [] }
      var centers = [samples.map { colors[$0] }.reduce(.zero, +) / Float(samples.count)]
      var nearest = samples.map { simd_distance_squared(colors[$0], centers[0]) }
      while centers.count < 6, let far = nearest.indices.max(by: { nearest[$0] < nearest[$1] }), nearest[far] > 0.006 {
        centers.append(colors[samples[far]])
        for i in samples.indices {
          nearest[i] = min(nearest[i], simd_distance_squared(colors[samples[i]], centers[centers.count - 1]))
        }
      }
      guard centers.count > 1 else { return [] }
      func group(_ c: Color) -> Int {
        centers.indices.min { simd_distance_squared(c, centers[$0]) < simd_distance_squared(c, centers[$1]) }!
      }
      var inWord = [Float](repeating: 0, count: centers.count)
      var inMargin = inWord
      for _ in 0..<6 {
        var sums = [Color](repeating: .zero, count: centers.count)
        inWord = inWord.map { _ in 0 }
        inMargin = inWord
        for i in samples {
          let k = group(colors[i])
          sums[k] += colors[i]
          if zones[i] == 2 { inWord[k] += 1 } else { inMargin[k] += 1 }
        }
        for k in centers.indices where inWord[k] + inMargin[k] > 0 { centers[k] = sums[k] / (inWord[k] + inMargin[k]) }
      }
      let wordCount = max(1, inWord.reduce(0, +))
      let marginCount = max(1, inMargin.reduce(0, +))
      let share = inWord.map { $0 / wordCount }
      let spill = centers.indices.map { inMargin[$0] / marginCount / max(share[$0], 0.001) }
      let groups = colors.map(group)
      var found: Set<[Int]> = []
      for main in centers.indices where share[main] > 0.05 && spill[main] < 1 {
        let ground = centers.indices.filter { $0 != main && spill[$0] > 0.6 }
        // Shaded letters have more than one color, all nearer the main one than the background.
        let shades = centers.indices.filter { k in
          if k == main { return true }
          if ground.contains(k) { return false }
          let toMain = simd_distance(centers[k], centers[main])
          return !ground.contains { toMain >= 0.8 * simd_distance(centers[k], centers[$0]) }
        }
        found.insert(shades)
        found.insert([main])
      }
      // In a fixed order, so that a cover is drawn the same way every time.
      return found.sorted { $0.lexicographicallyPrecedes($1) }.map { letter in
        groups.map { letter.contains($0) ? 1 : 0 }
      }
    }

    /// Letters as whatever is lighter, or darker, than what's around it.
    private func local() -> [[Float]] {
      let known = zones.indices.filter { zones[$0] > 0 }
      let mean = known.map { colors[$0] }.reduce(.zero, +) / Float(known.count)
      // The axis the colors vary most along.
      var axis = Color(0.6, 0.64, 0.48)
      for _ in 0..<10 {
        var next = Color.zero
        for i in known { let d = colors[i] - mean; next += d * simd_dot(d, axis) }
        guard simd_length(next) > 1e-6 else { break }
        axis = simd_normalize(next)
      }
      return [Color(1, 0, 0), axis].flatMap { axis -> [[Float]] in
        let values = colors.map { simd_dot($0 - mean, axis) }
        let around = PenDrawing.blur(values, columns, rows, sigma: Float(tall) * 0.45)
        return [Float(1), -1].map { sign -> [Float] in
          values.indices.map { (values[$0] - around[$0]) * sign > 0.05 ? 1 : 0 }
        }
      }
    }

    // MARK: Scoring

    func mask(_ split: Split) -> [Float] {
      colors.indices.map {
        guard zones[$0] > 0 else { return 0 }
        let amount = Self.amount(colors[$0], split.letter[$0], split.ground[$0], 0.4, 0.6)
        return max(amount * (split.gate?[$0] ?? 1), split.core?[$0] ?? 0)
      }
    }

    /// The parts of the mask that are thicker than a letter's strokes and go on past the word, or
    /// are thicker than any letter's, so they're picture.
    private func blobs(_ mask: [Float]) -> [Float]? {
      let thick = Float(tall) * 0.2
      let inside = distances { mask[$0] < 0.5 }
      var seen = [Bool](repeating: false, count: mask.count)
      var core = seen
      var any = false
      var stack: [Int] = []
      var shape: [Int] = []
      for start in mask.indices where !seen[start] && inside[start] > thick && inside[start] < 1e6 {
        guard fillThick(from: start, inside, over: thick, &seen, &stack, &shape) else { continue }
        any = true
        for i in shape { core[i] = true }
      }
      guard any else { return nil }
      let around = distances { core[$0] }
      return mask.indices.map { mask[$0] > 0.3 && around[$0] <= thick * 1.25 + 1 ? 1 : 0 }
    }

    /// Collects the thick pixels joined to `start` in `shape`, and tells whether they're picture.
    private func fillThick(
      from start: Int,
      _ inside: [Float],
      over thick: Float,
      _ seen: inout [Bool],
      _ stack: inout [Int],
      _ shape: inout [Int]
    ) -> Bool {
      seen[start] = true
      stack.append(start)
      shape = []
      var isPicture = false
      while let i = stack.popLast() {
        shape.append(i)
        if isPastLetters(i, inside[i], thick) { isPicture = true }
        let x = i % columns
        for j in [x > 0 ? i - 1 : -1, x < columns - 1 ? i + 1 : -1, i - columns, i + columns]
        where j >= 0 && j < inside.count && !seen[j] && inside[j] > thick {
          seen[j] = true
          stack.append(j)
        }
      }
      return isPicture
    }

    /// Whether a thick pixel, `depth` from its shape's edge, is off the word or thicker than any letter.
    @inline(__always) private func isPastLetters(_ i: Int, _ depth: Float, _ thick: Float) -> Bool {
      if zones[i] != 2 || depth > thick * 1.6 { return true }
      let x = i % columns
      let y = i / columns
      // Near the word's edge, and still thick there.
      let reach = Int(depth)
      return x - reach < margin - 1 || x + reach > columns - margin || y - reach < margin - 1
        || y + reach > rows - margin
    }

    /// How far each pixel is from the nearest one that matches.
    func distances(_ matches: (Int) -> Bool) -> [Float] {
      var result = colors.indices.map { matches($0) ? Float(0) : 1e9 }
      let w = columns
      let h = rows
      result.withUnsafeMutableBufferPointer { d in
        for y in 0..<h {
          var last: Float = 1e9
          for x in 0..<w {
            let i = y * w + x
            var least = min(d[i], last + 1)
            if y > 0 {
              least = min(least, d[i - w] + 1)
              if x > 0 { least = min(least, d[i - w - 1] + 1.414) }
              if x < w - 1 { least = min(least, d[i - w + 1] + 1.414) }
            }
            d[i] = least
            last = least
          }
        }
        for y in stride(from: h - 1, through: 0, by: -1) {
          var last: Float = 1e9
          for x in stride(from: w - 1, through: 0, by: -1) {
            let i = y * w + x
            var least = min(d[i], last + 1)
            if y < h - 1 {
              least = min(least, d[i + w] + 1)
              if x < w - 1 { least = min(least, d[i + w + 1] + 1.414) }
              if x > 0 { least = min(least, d[i + w - 1] + 1.414) }
            }
            d[i] = least
            last = least
          }
        }
      }
      return result
    }

    private func scored(_ split: Split) -> Split {
      var split = colored(split)
      split.score = score(mask(split))
      return split
    }

    /// The split with its overall colors.
    func colored(_ split: Split) -> Split {
      var split = split
      let mask = mask(split)
      var sum = Color.zero
      var count: Float = 0
      var rest = Color.zero
      var restCount: Float = 0
      for i in mask.indices where zones[i] == 2 {
        if mask[i] > 0.5 {
          sum += colors[i]
          count += 1
        } else {
          rest += colors[i]
          restCount += 1
        }
      }
      split.color = sum / max(count, 1)
      split.backdrop = rest / max(restCount, 1)
      return split
    }

    /// The ink in a mask, and the part of it in shapes that could be letters.
    private struct Tally {
      /// On the word, in shapes like letters.
      var good: Float = 0
      /// On the word.
      var all: Float = 0
      /// Past the word.
      var beyond: Float = 0
      var letters: Float = 0
      var top: Float
      var bottom: Float = 0
    }

    /// A shape of joined ink.
    private struct Shape {
      var area: Float = 0
      var onWord: Float = 0
      /// How much of it is cut off by the patch's edge.
      var front: Float = 0
      var low: SIMD2<Int>
      var high = SIMD2(0, 0)
    }

    /// How much this looks like the word that was read here, 0 to 1: shapes as tall as letters, about
    /// as many as there should be, with crisp edges, and little else.
    func score(_ found: [Float], traced: Bool = false) -> Float {
      var mask = found
      var tally = Tally(top: Float(rows))
      if !traced { dropBlobs(&mask, &tally) }
      var seen = [Bool](repeating: false, count: mask.count)
      var stack: [Int] = []
      var edges: [Float] = []
      for start in mask.indices where !seen[start] && mask[start] > 0.5 && zones[start] == 2 {
        add(fillInk(from: start, mask, &seen, &stack, &edges), to: &tally)
      }
      return rating(tally, edges, found)
    }

    /// Takes the picture out of a mask, and counts what's lost with it.
    private func dropBlobs(_ mask: inout [Float], _ tally: inout Tally) {
      guard let blobs = blobs(mask) else { return }
      for i in mask.indices where blobs[i] > 0 && mask[i] > 0.5 {
        mask[i] = 0
        if zones[i] == 2 { tally.all += 1 } else { tally.beyond += 1 }
      }
    }

    /// Measures the ink joined to `start`, and adds how far the colors on its edges are apart to `edges`.
    private func fillInk(
      from start: Int,
      _ mask: [Float],
      _ seen: inout [Bool],
      _ stack: inout [Int],
      _ edges: inout [Float]
    ) -> Shape {
      seen[start] = true
      stack.append(start)
      var shape = Shape(low: SIMD2(columns, rows))
      while let i = stack.popLast() {
        let x = i % columns
        let y = i / columns
        shape.area += 1
        if zones[i] == 2 { shape.onWord += 1 }
        shape.low = SIMD2(min(shape.low.x, x), min(shape.low.y, y))
        shape.high = SIMD2(max(shape.high.x, x), max(shape.high.y, y))
        if isRim(x, y) { shape.front += 1 }
        for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
          let nx = x + dx
          let ny = y + dy
          guard nx >= 0, ny >= 0, nx < columns, ny < rows else { continue }
          let j = ny * columns + nx
          if mask[j] > 0.5 {
            if !seen[j] { seen[j] = true; stack.append(j) }
          } else if zones[i] == 2 {
            // A step further, past the soft edge.
            let bx = min(max(nx + dx, 0), columns - 1)
            let by = min(max(ny + dy, 0), rows - 1)
            edges.append(simd_distance(colors[i], colors[by * columns + bx]))
          }
        }
      }
      return shape
    }

    @inline(__always) private func isRim(_ x: Int, _ y: Int) -> Bool {
      x == 0 || y == 0 || x == columns - 1 || y == rows - 1
    }

    /// Counts a shape's ink, and its letters if it's as tall as one.
    private func add(_ shape: Shape, to tally: inout Tally) {
      let height = Float(tall)
      tally.all += shape.onWord
      tally.beyond += shape.area - shape.onWord
      let size = SIMD2(Float(shape.high.x - shape.low.x + 1), Float(shape.high.y - shape.low.y + 1))
      guard size.y > height * (box.hasLowercase ? 0.25 : 0.42), shape.front < height * 0.5,
        shape.area > height * height * 0.02
      else { return }
      // Capitals are as tall as the word.
      tally.good += shape.onWord * (box.hasLowercase ? 1 : min(1, size.y / height / 0.5))
      tally.top = min(tally.top, Float(shape.low.y))
      tally.bottom = max(tally.bottom, Float(shape.high.y + 1))
      // Letters that touch are one shape.
      tally.letters += max(1, (size.x / (height * 0.85)).rounded())
    }

    private func rating(_ tally: Tally, _ edges: [Float], _ found: [Float]) -> Float {
      let word = Float(zones.count { $0 == 2 })
      let cover = tally.all / word
      guard cover > 0.03, cover < 0.75, tally.letters > 0 else { return 0 }
      let full = box.hasLowercase ? min(1, (tally.bottom - tally.top) / Float(tall) / 0.6) : 1
      let expected = Float(box.letters)
      let count = min(tally.letters, expected) / max(tally.letters, expected)
      // Real edges are about as clear all the way around. Where they aren't, the split cuts through
      // a letter or runs along the picture.
      let clear = Self.portion(0.75, of: edges)
      let even = edges.reduce(0) { $0 + min(1, $1 / max(clear * 0.6, 0.01)) } / Float(max(edges.count, 1))
      let crisp = min(1, clear / 0.2) * even
      // Letters end where the word does.
      let spill = min(1, tally.beyond / max(Float(zones.count { $0 == 1 }), 1) / cover)
      let fits = PenDrawing.step(0.75, 0.6, cover)
      return tally.good / tally.all * full * (0.35 + 0.65 * count) * (0.2 + 0.8 * crisp) * fits * (1 - 0.85 * spill)
        / (1 + 0.07 * specks(found) / expected)
    }

    /// How many specks there are on the word, both of ink and of paper.
    func specks(_ mask: [Float]) -> Float {
      let small = max(3, tall * tall / 200)
      var seen = [Bool](repeating: false, count: mask.count)
      var stack: [Int] = []
      var count: Float = 0
      for start in mask.indices where !seen[start] && zones[start] == 2 {
        let ink = mask[start] > 0.5
        seen[start] = true
        stack.append(start)
        var area = 0
        while let i = stack.popLast() {
          area += 1
          let x = i % columns
          for j in [x > 0 ? i - 1 : -1, x < columns - 1 ? i + 1 : -1, i - columns, i + columns]
          where j >= 0 && j < mask.count && !seen[j] && zones[j] > 0 && (mask[j] > 0.5) == ink {
            seen[j] = true
            stack.append(j)
          }
        }
        if area < small { count += 1 }
      }
      return count
    }

    // MARK: Drawing

    /// 0 for the background's color, 1 for the letters'.
    @inline(__always) private static func amount(
      _ c: Color,
      _ letter: Color,
      _ ground: Color,
      _ low: Float,
      _ high: Float
    ) -> Float {
      let axis = letter - ground
      let reach = simd_length_squared(axis)
      guard reach > 0.004 else { return 0 }
      let along = PenDrawing.step(low, high, simd_dot(c - ground, axis) / reach)
      guard along > 0 else { return 0 }
      // A third color, as far from the letters' as the background is, isn't a letter.
      let off = simd_distance(c, letter) / reach.squareRoot()
      return min(along, 1 - PenDrawing.step(0.6, 0.85, off))
    }

    /// How much of a pixel the letters' color covers, if it's a mix of theirs and the background's.
    @inline(__always) static func share(_ c: Color, _ letter: Color, _ ground: Color) -> Float {
      let axis = letter - ground
      let reach = simd_length_squared(axis)
      guard reach > 0.004 else { return 0 }
      let share = min(1, max(0, simd_dot(c - ground, axis) / reach))
      let off = simd_distance(c, ground + axis * share) / reach.squareRoot()
      return share * (1 - PenDrawing.step(0.15, 0.4, off))
    }

    /// Adds the thin strokes that `solid` misses, which are too narrow to show the letters' full color:
    /// lines in the shares of it that run on from a letter.
    static func addThin(_ solid: inout [Float], _ share: [Float], _ w: Int, _ h: Int, limit: Int) {
      // On a restless background, lines like these are everywhere.
      var rest: [Float] = []
      for y in stride(from: 3, to: h - 3, by: 2) {
        for x in stride(from: 3, to: w - 3, by: 2) {
          let i = y * w + x
          guard share[i] >= 0, solid[i] < 0.1, solid[i - 3] < 0.1, solid[i + 3] < 0.1, solid[i - 3 * w] < 0.1,
            solid[i + 3 * w] < 0.1
          else { continue }
          rest.append(share[i])
        }
      }
      let noise = portion(0.85, of: rest)
      guard noise < 0.07 else { return }
      let least = max(0.14, noise * 5)
      func isLine(_ i: Int, _ x: Int, _ y: Int) -> Bool {
        let own = share[i]
        guard own > least else { return false }
        for (dx, dy) in [(1, 0), (0, 1), (1, 1), (-1, 1)] {
          var sides = 0
          for side in [1, -1] {
            var low = own
            for n in 1...3 {
              let u = x + dx * n * side
              let v = y + dy * n * side
              guard u >= 0, v >= 0, u < w, v < h else { break }
              low = min(low, max(0, share[v * w + u]))
            }
            if low < own * 0.45 { sides += 1 }
          }
          if sides == 2 { return true }
        }
        return false
      }
      var steps = [Int](repeating: -1, count: w * h)
      var queue: [Int] = []
      for i in 0..<w * h where solid[i] > 0.5 { steps[i] = 0; queue.append(i) }
      var next = 0
      while next < queue.count {
        let i = queue[next]
        next += 1
        guard steps[i] < limit else { continue }
        let x = i % w
        let y = i / w
        for v in max(0, y - 1)...min(h - 1, y + 1) {
          for u in max(0, x - 1)...min(w - 1, x + 1) {
            let j = v * w + u
            guard steps[j] < 0, isLine(j, u, v) else { continue }
            steps[j] = steps[i] + 1
            solid[j] = max(solid[j], min(1, share[j] * 1.5 + 0.2))
            queue.append(j)
          }
        }
      }
    }

    /// The split on the cover's own pixels.
    func amounts(_ split: Split, _ image: Cover, except others: [Box]) -> [Float] {
      let soft = mask(split)
      var result = [Float](repeating: 0, count: box.columns * box.rows)
      // Small print loses contrast to blur, so it's drawn a little heavier.
      let low: Float = box.tall < 30 ? 0.25 : 0.34
      let high: Float = box.tall < 30 ? 0.62 : 0.68
      let size = SIMD2(Float(columns - 2 * margin), Float(tall))
      let picture = split.traced ? nil : blobs(soft)
      let plain = isEven(split, soft)
      // What stands out from an even background, in any color.
      var any = [Float](repeating: 0, count: plain ? result.count : 0)
      let reach = simd_distance(split.color, split.backdrop)
      var shares = [Float](repeating: -1, count: result.count)
      for y in 0..<box.rows {
        for x in 0..<box.columns where box.zone(x, y) > 0 {
          let p = simd_clamp(
            box.place(x, y) * size + Float(margin) - 0.5,
            .zero,
            SIMD2(Float(columns) - 1.001, Float(rows) - 1.001)
          )
          let i = Int(p.y) * columns + Int(p.x)
          let f = p - SIMD2(Float(Int(p.x)), Float(Int(p.y)))
          func at(_ map: [Color]) -> Color {
            (map[i] * (1 - f.x) + map[i + 1] * f.x) * (1 - f.y)
              + (map[i + columns] * (1 - f.x) + map[i + columns + 1] * f.x) * f.y
          }
          let color = image.color(x + box.minX, y + box.minY)
          let letter = at(split.letter)
          let ground = at(split.ground)
          var amount = Self.amount(color, letter, ground, low, high)
          func at(_ map: [Float]) -> Float {
            (map[i] * (1 - f.x) + map[i + 1] * f.x) * (1 - f.y)
              + (map[i + columns] * (1 - f.x) + map[i + columns + 1] * f.x) * f.y
          }
          if amount > 0, let gate = split.gate { amount *= at(gate) }
          if amount < 1, let core = split.core { amount = max(amount, at(core)) }
          let clear = 1 - (picture.map(at) ?? 0)
          amount *= clear
          let stands = plain ? clear * PenDrawing.step(low, high, simd_distance(color, at(split.ground)) / reach) : 0
          if amount > 0 || stands > 0,
            others.contains(where: { $0.zone(x + box.minX - $0.minX, y + box.minY - $0.minY) > 0 })
          {
            continue
          }
          result[y * box.columns + x] = amount
          shares[y * box.columns + x] = Self.share(color, letter, ground)
          if plain { any[y * box.columns + x] = stands }
        }
      }
      Self.addThin(&result, shares, box.columns, box.rows, limit: Int(box.tall * 0.3) + 2)
      if plain { addShapes(&result, from: any) }
      dropStrays(&result, plain: plain)
      return result
    }

    /// Whether the background is one color, so that nothing in it can be mistaken for a letter.
    private func isEven(_ split: Split, _ mask: [Float]) -> Bool {
      var off = mask.indices.filter { zones[$0] > 0 && mask[$0] < 0.05 }.map {
        simd_distance(colors[$0], split.backdrop)
      }
      guard !off.isEmpty else { return false }
      off.sort()
      return off[off.count * 85 / 100] < 0.2 * simd_distance(split.color, split.backdrop)
    }

    /// Adds letters in other colors than the word's: shapes tall enough for one that hardly leave the box and
    /// have little ink yet.
    private func addShapes(_ ink: inout [Float], from any: [Float]) {
      let w = box.columns
      let h = box.rows
      var seen = [Bool](repeating: false, count: w * h)
      var stack: [Int] = []
      var shape: [Int] = []
      for start in 0..<w * h where !seen[start] && any[start] > 0 {
        stack = [start]
        shape = []
        seen[start] = true
        var front: Float = 0
        var inked = 0
        var top = Float.infinity
        var bottom = -Float.infinity
        while let i = stack.popLast() {
          shape.append(i)
          if ink[i] > 0.5 { inked += 1 }
          let x = i % w
          let y = i / w
          let down = box.place(x, y).y
          top = min(top, down)
          bottom = max(bottom, down)
          for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
            let nx = x + dx
            let ny = y + dy
            guard nx >= 0, ny >= 0, nx < w, ny < h, box.zone(nx, ny) > 0 else { front += 1; continue }
            let j = ny * w + nx
            if !seen[j], any[j] > 0 { seen[j] = true; stack.append(j) }
          }
        }
        guard bottom - top > 0.15, front < box.tall * 0.4, inked * 2 < shape.count else { continue }
        for i in shape { ink[i] = max(ink[i], any[i]) }
      }
    }

    /// Removes shapes that run out of the box along a wide front, which are part of the picture, and
    /// shapes that aren't on the word at all.
    private func dropStrays(_ ink: inout [Float], plain: Bool) {
      let count = box.columns * box.rows
      var seen = [Bool](repeating: false, count: count)
      var shape: [Int] = []
      for start in 0..<count where !seen[start] && ink[start] > 0.3 {
        let extent = fill(from: start, ink, &seen, &shape)
        dropStray(shape, extent, &ink, plain: plain)
      }
      dropFaint(&ink)
    }

    /// How a shape on the cover's own pixels lies on the word.
    private struct Extent {
      /// How many of its pixels are at the box's edge.
      var front = 0
      var onWord = 0
      /// Where its part on the word starts and ends, 0 to 1 down the word.
      var top: Float = 1
      var bottom: Float = 0
    }

    /// Collects the ink joined to `start` in `shape`, and measures it.
    private func fill(from start: Int, _ ink: [Float], _ seen: inout [Bool], _ shape: inout [Int]) -> Extent {
      let w = box.columns
      let h = box.rows
      var stack = [start]
      shape = []
      seen[start] = true
      var extent = Extent()
      while let i = stack.popLast() {
        shape.append(i)
        let x = i % w
        let y = i / w
        if box.zone(x, y) == 2 {
          extent.onWord += 1
          let down = box.place(x, y).y
          extent.top = min(extent.top, down)
          extent.bottom = max(extent.bottom, down)
        }
        var edge = false
        for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
          let nx = x + dx
          let ny = y + dy
          guard nx >= 0, ny >= 0, nx < w, ny < h, box.zone(nx, ny) > 0 else { edge = true; continue }
          let j = ny * w + nx
          if !seen[j], ink[j] > 0.3 { seen[j] = true; stack.append(j) }
        }
        if edge { extent.front += 1 }
      }
      return extent
    }

    /// Clears a shape if it's a stray, or only its part off the word if it's a letter that touches the picture.
    private func dropStray(_ shape: [Int], _ extent: Extent, _ ink: inout [Float], plain: Bool) {
      let front = extent.front
      // The end of something outside the box, such as a word nearby.
      let scrap = front > 2 && extent.bottom - extent.top < 0.4
      guard scrap || Float(front) > box.tall * 0.5 || extent.onWord * 3 < shape.count else { return }
      let letter = !scrap && extent.onWord * 4 > shape.count * 3
      if plain, letter || front <= 2 { return }
      for i in shape where !letter || box.zone(i % box.columns, i / box.columns) != 2 { ink[i] = 0 }
    }

    /// Clears faint patches that belong to no shape.
    private func dropFaint(_ ink: inout [Float]) {
      let w = box.columns
      let h = box.rows
      let solid = ink
      for i in 0..<w * h where solid[i] > 0 && solid[i] <= 0.3 {
        let x = i % w
        let y = i / w
        var near = false
        for ny in max(0, y - 1)...min(h - 1, y + 1) {
          for nx in max(0, x - 1)...min(w - 1, x + 1) where solid[ny * w + nx] > 0.3 { near = true }
        }
        if !near { ink[i] = 0 }
      }
    }

    /// The value that this share of the others, all 0 to 2, are under.
    static func portion(_ share: Float, of values: [Float]) -> Float {
      guard !values.isEmpty else { return 0 }
      var bins = [Int](repeating: 0, count: 512)
      for value in values { bins[min(511, max(0, Int(value * 256)))] += 1 }
      var left = Int(Float(values.count) * share)
      for (bin, count) in bins.enumerated() {
        if left < count { return (Float(bin) + 0.5) / 256 }
        left -= count
      }
      return 2
    }

    private static func middle(_ values: [Color]) -> Color {
      func middle(_ values: [Float]) -> Float { values.sorted()[values.count / 2] }
      return Color(middle(values.map(\.x)), middle(values.map(\.y)), middle(values.map(\.z)))
    }
  }
}
