import Foundation
import simd

/// Checks a split against how letters are built: strokes of one width, with a clear edge on both
/// sides, in one color that changes little across the word. A cloud or a glow of the letters' color
/// has none of these, even where it touches them.
extension Lettering.Patch {
  typealias Color = Lettering.Color

  /// A mask cut down to its strokes.
  struct Strokes {
    /// How wide a stroke usually is, in patch pixels.
    var width: Float
    /// The mask without the parts that aren't strokes.
    var mask: [Float]
    /// How much of the mask is strokes, 0 to 1.
    var share: Float
  }

  /// How clear the edge of a shape is at `i`, whose outside is at `i + d`. A color that keeps
  /// changing at the same rate on both sides isn't an edge.
  @inline(__always) private func edge(_ i: Int, _ x: Int, _ y: Int, _ dx: Int, _ dy: Int) -> Float {
    @inline(__always) func at(_ n: Int) -> Color? {
      let u = x + n * dx
      let v = y + n * dy
      return u >= 0 && v >= 0 && u < columns && v < rows ? colors[v * columns + u] : nil
    }
    guard let out = at(2) ?? at(1) else { return 0 }
    let axis = out - colors[i]
    let jump = simd_length(axis)
    guard jump > 0.05 else { return 0 }
    let on = at(4).map { simd_dot($0 - out, axis) / (jump * jump) } ?? 0
    let before = at(-2).map { simd_dot(colors[i] - $0, axis) / (jump * jump) } ?? 0
    let slope = max(0, min(1, on)) + max(0, min(1, before))
    return PenDrawing.step(0.05, 0.11, jump) * (1 - PenDrawing.step(0.7, 1.5, slope))
  }

  /// A straight way across a shape, from edge to edge.
  private struct Run {
    var start: Int, step: Int, count: Int
    var length: Float, clear: Float
  }

  /// The ways across the shapes in one direction whose ends are both edges. `across` keeps the length of
  /// the shortest clear one at each pixel.
  private func addRuns(
    _ dx: Int,
    _ dy: Int,
    _ on: UnsafeBufferPointer<Bool>,
    _ across: UnsafeMutableBufferPointer<Float>,
    to runs: inout [Run]
  ) {
    let w = columns
    let d = dy * w + dx
    let unit: Float = dx * dy == 0 ? 1 : 1.4142
    for y in 0..<rows {
      for x in 0..<w where on[y * w + x] {
        let i = y * w + x
        if x >= dx, x - dx < w, y >= dy, on[i - d] { continue }
        let count = runLength(x, y, dx, dy, on)
        var clear = edge(i, x, y, -dx, -dy)
        if clear > 0 {
          clear = min(clear, edge(i + (count - 1) * d, x + (count - 1) * dx, y + (count - 1) * dy, dx, dy))
        }
        guard clear > 0 else { continue }
        let run = Run(start: i, step: d, count: count, length: Float(count) * unit, clear: clear)
        runs.append(run)
        guard clear > 0.5 else { continue }
        for k in 0..<count { across[i + k * d] = min(across[i + k * d], run.length) }
      }
    }
  }

  /// How many pixels in a row are on, from this one.
  @inline(__always) private func runLength(
    _ x: Int,
    _ y: Int,
    _ dx: Int,
    _ dy: Int,
    _ on: UnsafeBufferPointer<Bool>
  ) -> Int {
    var count = 1
    var u = x + dx
    var v = y + dy
    while u >= 0, u < columns, v < rows, on[v * columns + u] { count += 1; u += dx; v += dy }
    return count
  }

  /// How sure it is that each pixel is on a stroke of this width: how clear the best of the runs over it is.
  private func support(_ runs: [Run], width: Float) -> [Float] {
    var support = [Float](repeating: 0, count: zones.count)
    let low = width * 1.4 + 1
    let high = width * 2 + 2
    for run in runs where run.clear > 0 && run.length < high {
      let vote = run.clear * (1 - PenDrawing.step(low, high, run.length))
      for k in 0..<run.count { support[run.start + k * run.step] = max(support[run.start + k * run.step], vote) }
    }
    return support
  }

  func strokes(_ mask: [Float]) -> Strokes? {
    let on = mask.indices.map { mask[$0] > 0.5 && zones[$0] > 0 }
    var runs: [Run] = []
    runs.reserveCapacity(2000)
    // The shortest clear way across each pixel.
    var across = [Float](repeating: .infinity, count: mask.count)
    on.withUnsafeBufferPointer { on in
      across.withUnsafeMutableBufferPointer { across in
        for (dx, dy) in [(1, 0), (0, 1), (1, 1), (-1, 1)] { addRuns(dx, dy, on, across, to: &runs) }
      }
    }
    let widths = across.indices.filter { zones[$0] == 2 && across[$0] < Float(tall) * 0.5 }.map { across[$0] / 64 }
    guard widths.count > tall / 2 else { return nil }
    let width = max(1, Self.portion(0.5, of: widths) * 64)
    let support = support(runs, width: width)
    // Where strokes meet there's no short way across, so they reach a little further.
    let away = distances { support[$0] > 0.5 }
    let reach = max(1, width * 0.7)
    var kept: Float = 0
    var all: Float = 0
    let cut = mask.indices.map { i -> Float in
      guard zones[i] > 0 else { return 0 }
      let amount = mask[i] * max(on[i] ? 0 : 1, 1 - PenDrawing.step(reach, reach + 1.5, away[i]))
      if on[i] { all += 1; kept += amount / mask[i] }
      return amount
    }
    return Strokes(width: width, mask: cut, share: kept / max(all, 1))
  }

  /// The letters' color at every pixel, as one color or an even gradient over the whole word, and
  /// how far the letters stray from it.
  func ink(of mask: [Float]) -> (colors: [Color], stray: Float)? {
    func basis(_ i: Int) -> Color {
      Color(
        1,
        (Float(i % columns) + 0.5 - Float(columns) / 2) / Float(columns - 2 * margin),
        (Float(i / columns) + 0.5 - Float(rows) / 2) / Float(tall)
      )
    }
    // The insides of strokes, or the middles of thin ones.
    let inside = distances { mask[$0] <= 0.5 }
    let deep = inside.indices.filter { zones[$0] == 2 && mask[$0] > 0.5 }.map { inside[$0] }.sorted()
    guard deep.count > 10 else { return nil }
    let middle = min(2, deep[deep.count * 6 / 10])
    let seeds = mask.indices.filter { zones[$0] == 2 && mask[$0] > 0.5 && inside[$0] >= middle }
    guard seeds.count > 6 else { return nil }
    var fit = simd_float3x3(diagonal: .zero)
    for turn in 0..<4 {
      var a = simd_float3x3(diagonal: .zero)
      var b = a
      for i in seeds {
        let q = basis(i)
        let weight = turn == 0 ? 1 : min(1, 0.05 / max(simd_distance(colors[i], fit * q), 0.001))
        for j in 0..<3 {
          a[j] += q * (weight * q[j])
          b[j] += colors[i] * (weight * q[j])
        }
      }
      let pull = 0.004 * a[0].x
      a[1].y += pull
      a[2].z += pull
      fit = b * a.inverse
    }
    let strays = seeds.map { simd_distance(colors[$0], fit * basis($0)) }.sorted()
    return (colors.indices.map { fit * basis($0) }, strays[strays.count / 2])
  }

  /// The split drawn again from its strokes: their color is looked for over the whole word, whatever
  /// is behind it, and only strokes are kept.
  func traced(_ split: Lettering.Split) -> Lettering.Split {
    guard !split.letter.isEmpty else { return split }
    // Dotted letters on an even background have no strokes to go by.
    if split.isSure, specks(mask(split)) > 2 * Float(box.letters) { return split }
    var best = split
    let first = strokes(mask(split))
    best.score = first.map(worth) ?? 0
    var tried = first.map { [($0, best.score)] } ?? []
    if best.score < 0.85 {
      for start in shades() {
        guard let cut = strokes(start) else { continue }
        tried.append((cut, worth(cut)))
      }
      tried.sort { $0.1 > $1.1 }
    }
    for (start, _) in tried.prefix(best.score < 0.85 ? 4 : 1) { retrace(start, &best) }
    return split.isSure && best.score < 0.45 ? split : best
  }

  /// Draws strokes again in their own color for as long as that makes them more like the word, and
  /// keeps the split in `best` when it beats the one there.
  private func retrace(_ start: Strokes, _ best: inout Lettering.Split) {
    var current = start
    var reached: Float = 0
    for _ in 0..<2 {
      guard let ink = ink(of: current.mask) else { break }
      var improved = false
      for mask in [current.mask] + inked(ink) {
        guard let (split, result) = redrawn(mask, in: ink.colors) else { continue }
        let value = worth(result)
        if value > reached {
          reached = value
          current = result
          improved = true
        }
        if value > best.score {
          best = colored(split)
          best.traced = true
          best.score = value
        }
      }
      if !improved { break }
    }
  }

  /// Everything in the letters' color, from the closest matches to looser ones.
  private func inked(_ ink: (colors: [Color], stray: Float)) -> [[Float]] {
    let near = min(0.1, max(0.04, ink.stray * 2.5))
    return [near, near * 1.7, near * 2.8].map { reach in
      colors.indices.map { zones[$0] > 0 && simd_distance(colors[$0], ink.colors[$0]) < reach ? 1 : 0 }
    }
  }

  /// The split that a mask's strokes make in this color, and the strokes in it.
  private func redrawn(_ start: [Float], in letter: [Color]) -> (Lettering.Split, Strokes)? {
    guard let cut = strokes(start), var next = fitted(cut.mask, letter: letter) else { return nil }
    let away = distances { cut.mask[$0] > 0.5 }
    next.gate = away.map { PenDrawing.step(2.2, 1.2, $0) }
    next.core = nil
    guard let result = strokes(mask(next)) else { return nil }
    let near = distances { result.mask[$0] > 0.5 }
    next.gate = near.map { PenDrawing.step(1.9, 0.9, $0) }
    return (next, result)
  }

  /// Everything on the word in one color, for each of the colors there.
  private func shades() -> [[Float]] {
    let every = max(1, colors.count / 2500)
    let samples = stride(from: 0, to: colors.count, by: every).filter { zones[$0] == 2 }
    guard samples.count > 20 else { return [] }
    var centers = [colors[samples[samples.count / 2]]]
    var nearest = samples.map { simd_distance_squared(colors[$0], centers[0]) }
    while centers.count < 12, let far = nearest.indices.max(by: { nearest[$0] < nearest[$1] }), nearest[far] > 0.005 {
      centers.append(colors[samples[far]])
      for i in samples.indices {
        nearest[i] = min(nearest[i], simd_distance_squared(colors[samples[i]], centers[centers.count - 1]))
      }
    }
    for _ in 0..<5 {
      var sums = [Color](repeating: .zero, count: centers.count)
      var counts = [Float](repeating: 0, count: centers.count)
      for i in samples {
        let k = centers.indices.min {
          simd_distance_squared(colors[i], centers[$0]) < simd_distance_squared(colors[i], centers[$1])
        }!
        sums[k] += colors[i]
        counts[k] += 1
      }
      for k in centers.indices where counts[k] > 0 { centers[k] = sums[k] / counts[k] }
    }
    return centers.flatMap { center in
      [Float(0.07), 0.13].map { reach in
        colors.indices.map { zones[$0] > 0 && simd_distance(colors[$0], center) < reach ? 1 : 0 }
      }
    }
  }

  /// How much a set of strokes looks like the word.
  private func worth(_ strokes: Strokes) -> Float {
    var on: Float = 0
    var spill: Float = 0
    var ink = Color.zero
    var paper = Color.zero
    var rest: Float = 0
    for i in strokes.mask.indices where zones[i] > 0 {
      if strokes.mask[i] > 0.5 {
        if zones[i] == 2 { on += 1; ink += colors[i] } else { spill += 1 }
      } else if zones[i] == 2 {
        rest += 1
        paper += colors[i]
      }
    }
    // The word is written on what surrounds it. If most of that is nearer the ink's color than the
    // rest of the word's, these are the gaps between the letters.
    ink /= max(on, 1)
    paper /= max(rest, 1)
    var around: Float = 0
    var alike: Float = 0
    for i in zones.indices where zones[i] == 1 {
      around += 1
      if simd_distance_squared(colors[i], ink) < simd_distance_squared(colors[i], paper) { alike += 1 }
    }
    let inverted = PenDrawing.step(0.3, 0.7, alike / max(around, 1))
    return score(strokes.mask, traced: true) * (0.4 + 0.6 * strokes.share) * spanned(strokes.mask)
      * (1 - 0.8 * inverted) * (1 - 0.5 * min(1, spill / max(on, 1) / 0.4))
  }

  /// Letters follow each other without a gap wide enough for another.
  private func spanned(_ mask: [Float]) -> Float {
    let few = Float(tall) * 0.03
    var gap: Float = 0
    var widest: Float = 0
    var started = false
    for x in margin..<columns - margin {
      var ink: Float = 0
      for y in margin..<rows - margin where mask[y * columns + x] > 0.5 { ink += 1 }
      if ink > few {
        // What comes before the first letter is the box's, which is seldom exact.
        if started { widest = max(widest, gap) }
        started = true
        gap = 0
      } else {
        gap += 1
      }
    }
    let pitch = Float(columns - 2 * margin) / Float(box.letters)
    return started ? 1 - 0.7 * PenDrawing.step(0.7, 1.4, widest / max(pitch, 1)) : 0
  }
}
