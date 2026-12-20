import Foundation

/// The driver's three halftone methods, as the HalftoneType PPD option names
/// them.
enum Halftone: String, CaseIterable {
  case threshold = "None", floydSteinberg = "FloydSteinberg", ordered = "Ordered"

  var label: String {
    switch self {
    case .threshold: return "Threshold"
    case .floydSteinberg: return "Floyd-Steinberg"
    case .ordered: return "Ordered"
    }
  }

  /// Turns 8-bit luminance (0 black, 255 white), one byte per dot in rows,
  /// into a dark-dot mask: 1 bit per dot, high bit first, each row padded to
  /// whole bytes.
  ///
  /// This is a copy of threshold_page() in src/rasterto4barcode_tspl.c, so
  /// the quality samples look the same as real prints. tests/test_filter.py
  /// checks that both give the same bytes for the same image. Change both
  /// together.
  func darkMask(luma: [UInt8], width: Int, height: Int, negative: Bool = false) -> [UInt8] {
    let bayer4: [[Int]] = [[15, 135, 45, 165], [195, 75, 225, 105], [60, 180, 30, 150], [240, 120, 210, 90]]
    let stride = (width + 7) / 8
    var bits = [UInt8](repeating: 0, count: stride * height)
    guard width > 0, height > 0, luma.count >= width * height else { return bits }
    var errors = [Int](repeating: 0, count: width + 2)
    var nextErrors = [Int](repeating: 0, count: width + 2)
    for y in 0..<height {
      if self == .floydSteinberg { for i in nextErrors.indices { nextErrors[i] = 0 } }
      for x in 0..<width {
        var value = Int(luma[y * width + x])
        var threshold = 128
        if self == .ordered { threshold = bayer4[y % 4][x % 4] }
        // Swift and C both truncate integer division towards zero.
        if self == .floydSteinberg { value = min(max(value + errors[x + 1] / 16, 0), 255) }
        var black = value < threshold
        if negative { black.toggle() }
        if black { bits[y * stride + x / 8] |= UInt8(0x80 >> (x % 8)) }
        if self == .floydSteinberg {
          let error = value - (black ? 0 : 255)
          errors[x + 2] += error * 7
          nextErrors[x] += error * 3
          nextErrors[x + 1] += error * 5
          nextErrors[x + 2] += error
        }
      }
      if self == .floydSteinberg { swap(&errors, &nextErrors) }
    }
    return bits
  }
}

/// Media settings that every sample label sets, as a print job does.
struct SampleMedia: Equatable {
  var paperType = "LabelGaps"
  var gapMM = 3
  var speed = 4
}

/// Labels that compare darkness and halftone: one label per darkness level,
/// each with the three halftones side by side on the same test image.
///
/// Darkness sets the print head heat for a whole label, so each level needs its
/// own label. Halftone is applied on the Mac before printing, so one label can
/// show all three.
enum QualitySamples {
  static let darknessLevels = [4, 8, 12, 15]
  static let dpi = 203.0

  /// The label size in dots for a PPD page size keyword, from its
  /// *PaperDimension line. Nil for custom sizes and unknown keywords.
  static func labelDots(ppd: String, pageSize: String) -> (width: Int, height: Int)? {
    guard SafeToken.isValid(pageSize) else { return nil }
    for line in ppd.split(whereSeparator: \.isNewline) {
      guard line.hasPrefix("*PaperDimension ") else { continue }
      let rest = line.dropFirst("*PaperDimension ".count)
      guard let colon = rest.firstIndex(of: ":") else { continue }
      let key = rest[..<colon].split(separator: "/").first.map(String.init) ?? ""
      guard key == pageSize else { continue }
      let numbers = rest[rest.index(after: colon)...]
        .replacingOccurrences(of: "\"", with: "")
        .split(separator: " ").compactMap { Double($0) }
      guard numbers.count == 2, numbers[0] > 0, numbers[1] > 0 else { return nil }
      return (Int(numbers[0] / 72 * dpi), Int(numbers[1] / 72 * dpi))
    }
    return nil
  }

  /// The test image for one halftone strip: a smooth gradient on the left and
  /// an 8-step grey wedge on the right, both white at the top and black at the
  /// bottom.
  static func stripImage(width: Int, height: Int) -> [UInt8] {
    var luma = [UInt8](repeating: 255, count: max(width, 0) * max(height, 0))
    guard width > 0, height > 1 else { return luma }
    let split = width / 2
    for y in 0..<height {
      let smooth = 255 - y * 255 / (height - 1)
      let step = 255 - min(y * 8 / height, 7) * 255 / 7
      for x in 0..<width { luma[y * width + x] = UInt8(x < split ? smooth : step) }
    }
    return luma
  }

  /// The TSPL commands for all sample labels, as one raw job.
  static func job(width: Int, height: Int, media: SampleMedia) -> Data {
    var data = Data()
    for darkness in darknessLevels {
      data.append(label(width: width, height: height, darkness: darkness, media: media))
    }
    return data
  }

  static func label(width: Int, height: Int, darkness: Int, media: SampleMedia) -> Data {
    let margin = 16, gutter = 8
    let wide = width >= 600
    let titleFont = wide ? "3" : "2", titleHeight = wide ? 24 : 20
    let columnWidth = max(((width - 2 * margin - 2 * gutter) / 3) / 8 * 8, 8)
    let headerFont = columnWidth >= 15 * 12 ? "2" : "1"
    let headerHeight = headerFont == "2" ? 20 : 12
    let barcodeHeight = min(max(height / 10, 40), 120)
    let top = margin + titleHeight + 8
    let stripTop = top + headerHeight + 4
    // A wider bottom margin: on a 4x6 label the last 10 dots were cut off.
    let footer = barcodeHeight + 8 + 12 + 2 * margin
    let stripHeight = max(height - stripTop - 8 - footer, 8)
    let image = stripImage(width: columnWidth, height: stripHeight)

    var out = Data()
    func add(_ text: String) { out.append(Data(text.utf8)) }
    add(String(format: "SIZE %.1f mm, %.1f mm\r\n", Double(width) * 25.4 / dpi, Double(height) * 25.4 / dpi))
    switch media.paperType {
    case "Continue": add("GAP 0 mm, 0 mm\r\n")
    case "LabelMark": add("BLINE \(media.gapMM) mm, 0 mm\r\n")
    default: add("GAP \(media.gapMM) mm, 0 mm\r\n")
    }
    add("REFERENCE 0,0\r\nDIRECTION 0,0\r\nSPEED \(media.speed)\r\nDENSITY \(darkness)\r\nCLS\r\n")
    add("TEXT \(margin),\(margin),\"\(titleFont)\",0,1,1,\"Darkness \(darkness)\"\r\n")
    for (index, halftone) in Halftone.allCases.enumerated() {
      let x = (margin + index * (columnWidth + gutter) + 7) / 8 * 8
      let name = halftone == .floydSteinberg && headerFont == "1" && columnWidth < 15 * 8 ? "Floyd" : halftone.label
      add("TEXT \(x),\(top),\"\(headerFont)\",0,1,1,\"\(name)\"\r\n")
      // TSPL bitmaps use 0 for a printed dot, the inverse of the mask.
      let bitmap = halftone.darkMask(luma: image, width: columnWidth, height: stripHeight).map { $0 ^ 0xFF }
      add("BITMAP \(x),\(stripTop),\(columnWidth / 8),\(stripHeight),0,")
      out.append(contentsOf: bitmap)
      add("\r\n")
    }
    let barcodeTop = height - footer + 8
    add("BARCODE \(margin),\(barcodeTop),\"128\",\(barcodeHeight),0,0,2,2,\"DARKNESS \(darkness)\"\r\n")
    add("TEXT \(margin),\(barcodeTop + barcodeHeight + 6),\"1\",0,1,1,\"Small text 0123456789\"\r\n")
    add("PRINT 1,1\r\n")
    return out
  }
}
