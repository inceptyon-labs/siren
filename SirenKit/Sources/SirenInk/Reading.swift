import Foundation
import simd

/// Works out a cover's words from several readings of it. Each reading misses some words, or reads two
/// lines as one, but they seldom make the same mistake.
extension PenDrawing.Word {
  /// The words that the readings agree on most, and those that only one has where nothing else is.
  public static func agreed(_ readings: [[PenDrawing.Word]]) -> [PenDrawing.Word] {
    // Each word with the readings that have it, and whether it's really two lines.
    var found: [(word: PenDrawing.Word, readings: Set<Int>, isTwoLines: Bool)] = []
    for (n, words) in readings.enumerated() {
      for word in words {
        let isTwoLines = readings.contains { word.isTwoLines(of: $0) }
        if let i = found.firstIndex(where: { $0.word.isSame(as: word) }) {
          found[i].readings.insert(n)
          if found[i].isTwoLines, !isTwoLines {
            found[i].word = word
            found[i].isTwoLines = false
          }
        } else {
          found.append((word, [n], isTwoLines))
        }
      }
    }
    let order = found.indices.sorted { a, b in
      if found[a].isTwoLines != found[b].isTwoLines { return found[b].isTwoLines }
      if found[a].readings.count != found[b].readings.count {
        return found[a].readings.count > found[b].readings.count
      }
      return a < b
    }
    var kept: [Int] = []
    for i in order {
      let word = found[i].word
      // Words in the same place are different guesses at one, unless a reading has both.
      let isTaken = kept.contains { k in
        (found[k].word.overlaps(word) || word.overlaps(found[k].word))
          && found[k].readings.isDisjoint(with: found[i].readings)
      }
      if !isTaken { kept.append(i) }
    }
    return kept.map { found[$0].word }
  }

  private var height: Float { simd_distance(topLeft, bottomLeft) }

  private func isSame(as other: PenDrawing.Word) -> Bool {
    let ratio = height / max(other.height, 1e-6)
    return ratio > 0.6 && ratio < 1.6 && overlaps(other) && other.overlaps(self) && isLike(other.text)
  }

  /// Whether at least three quarters of the letters are the same.
  private func isLike(_ other: String) -> Bool {
    let a = text.lowercased().filter { $0.isLetter || $0.isNumber }.map { $0 }
    let b = other.lowercased().filter { $0.isLetter || $0.isNumber }.map { $0 }
    guard !a.isEmpty, !b.isEmpty else { return text == other }
    var row = Array(0...b.count)
    for i in 1...a.count {
      var corner = row[0]
      row[0] = i
      for j in 1...b.count {
        let above = row[j]
        row[j] = min(above + 1, row[j - 1] + 1, corner + (a[i - 1] == b[j - 1] ? 0 : 1))
        corner = above
      }
    }
    return Float(row[b.count]) <= 0.25 * Float(max(a.count, b.count))
  }

  /// Whether a reading has two smaller words here, one above the other.
  private func isTwoLines(of reading: [PenDrawing.Word]) -> Bool {
    let parts = reading.filter { overlaps($0) && $0.height < 0.68 * height && $0.text.count > 1 }
    guard parts.count > 1 else { return false }
    let spans = parts.map { (from: place($0.topLeft), to: place($0.topRight), low: place($0.bottomLeft)) }
    for a in spans {
      for b in spans {
        let common = min(a.to.x, b.to.x) - max(a.from.x, b.from.x)
        if b.from.y > a.low.y - 0.25 * (a.low.y - a.from.y), common > 0.4 * min(a.to.x - a.from.x, b.to.x - b.from.x) {
          return true
        }
      }
    }
    return false
  }

  /// Where a point falls on the word: 0 to 1 across and down it.
  private func place(_ point: SIMD2<Float>) -> SIMD2<Float> {
    let across = topRight - topLeft
    let down = bottomLeft - topLeft
    let p = point - topLeft
    let det = across.x * down.y - across.y * down.x
    return SIMD2((p.x * down.y - p.y * down.x) / det, (across.x * p.y - across.y * p.x) / det)
  }
}

extension PenDrawing {
  /// A gray copy of a cover that can be easier to read: with its contrast evened out, so that no part
  /// is dim, or with only each pixel's darkest color, which sets white letters off from bright ones.
  /// `pixels` and the result are RGBX, `width * 4` bytes per row.
  public static func gray(_ pixels: [UInt8], width: Int, height: Int, evened: Bool) -> [UInt8] {
    let count = width * height
    var values = [Float](repeating: 0, count: count)
    for i in 0..<count {
      let r = Float(pixels[i * 4]) / 255
      let g = Float(pixels[i * 4 + 1]) / 255
      let b = Float(pixels[i * 4 + 2]) / 255
      values[i] = evened ? 0.299 * r + 0.587 * g + 0.114 * b : min(r, g, b)
    }
    if evened {
      let mean = blur(values, width, height, sigma: 40)
      let square = blur(values.map { $0 * $0 }, width, height, sigma: 40)
      for i in 0..<count {
        let spread = max(0.06, max(0, square[i] - mean[i] * mean[i]).squareRoot())
        values[i] = 0.5 + 0.22 * (values[i] - mean[i]) / spread
      }
    }
    var result = [UInt8](repeating: 255, count: count * 4)
    for i in 0..<count {
      let value = UInt8(max(0, min(255, values[i] * 255)))
      for c in 0..<3 { result[i * 4 + c] = value }
    }
    return result
  }
}
