import Foundation

// Minimal test runner: no XCTest, because Command Line Tools may not include
// it. Exits non-zero when a check fails.
var failures = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String, line: Int = #line) {
  if condition() { print("ok   \(name)") } else { print("FAIL \(name) (line \(line))"); failures += 1 }
}

// "halftone MODE WIDTH HEIGHT [negative]": reads luminance on stdin and writes
// the utility's dark-dot mask on stdout. tests/test_filter.py compares it
// with the filter's output for the same image.
if CommandLine.arguments.count >= 5, CommandLine.arguments[1] == "halftone" {
  let args = CommandLine.arguments
  guard let mode = Halftone(rawValue: args[2]), let width = Int(args[3]), let height = Int(args[4]) else { exit(2) }
  let luma = [UInt8](FileHandle.standardInput.readDataToEndOfFile())
  guard luma.count == width * height else { exit(3) }
  let mask = mode.darkMask(luma: luma, width: width, height: height, negative: args.count > 5 && args[5] == "negative")
  FileHandle.standardOutput.write(Data(mask))
  exit(0)
}

let ppdPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "resources/4B-2054N-open.ppd"
let ppd = try String(contentsOfFile: ppdPath, encoding: .isoLatin1)

// PPD parsing against the shipped PPD.
let groups = PPDParser.parse(ppd)
check(groups.map(\.label) == ["General", "Media", "Quality", "Finishing"], "groups in PPD order")
let options = Dictionary(uniqueKeysWithValues: groups.flatMap(\.options).map { ($0.keyword, $0) })
check(options["PageRegion"] == nil && options["Resolution"] == nil, "hidden options are skipped")
check(options["PageSize"]?.defaultChoice == "4x6.Fullbleed", "PageSize default")
check(options["PageSize"]?.choices.contains(PPDChoice(keyword: "58x38mm", label: "58 x 38 mm")) == true, "PageSize choice label")
check(options["PaperType"]?.label == "Media Tracking", "option label")
check(options["PaperType"]?.label(for: "LabelGaps") == "Labels with gaps", "choice label lookup")
check(options["GapsHeight"]?.choices.count == 7, "GapsHeight has 7 choices")
check(options["MirrorImage"]?.isBoolean == true, "Boolean option")
check(options["MirrorImage"]?.defaultChoice == "False", "Boolean default")
check(PPDParser.modelName(ppd) == "4B-2054N Open Driver", "model name")

// lpoptions -l output.
let lp = """
PageSize/Page Size: Custom.WIDTHxHEIGHT 58x38mm 2x4.Fullbleed 4x4.Fullbleed *4x6.Fullbleed
GapsHeight/Gap or mark height: 0 1 *2 3 4 5 6
MirrorImage/Mirror image: True *False
"""
let current = LpoptionsParser.currentChoices(lp)
check(current == ["PageSize": "4x6.Fullbleed", "GapsHeight": "2", "MirrorImage": "False"], "lpoptions current choices")

// Values passed to CUPS commands.
check(SafeToken.isValid("4BARCODE_4B_2054N_Open"), "queue name accepted")
check(SafeToken.isValid("4x6.Fullbleed"), "page size keyword accepted")
for bad in ["", "a b", "a;rm", "a'b", "a\"b", "a$b", "a`b", "a\\b", "é", "a\nb"] {
  check(!SafeToken.isValid(bad), "rejects \(bad.debugDescription)")
}
check((try? CUPS.optionArguments(["GapsHeight": "2", "PageSize": "4x6.Fullbleed"])) ==
        ["-o", "GapsHeight=2", "-o", "PageSize=4x6.Fullbleed"], "option arguments")
check((try? CUPS.optionArguments(["GapsHeight": "2'; rm -rf / '"])) == nil, "unsafe option refused")
check((try? CUPS.systemDefaultsCommand(queue: "Q1", choices: ["Darkness": "10"])) ==
        "/usr/sbin/lpadmin -p 'Q1' '-o' 'Darkness=10'", "admin command")
check((try? CUPS.systemDefaultsCommand(queue: "Q1\"; do evil", choices: [:])) == nil, "unsafe queue refused")

// ~/.cups/lpoptions editing.
check(LpoptionsFile.demoteDefault("Default Q PageSize=A\nDest R x=1\n", queue: "Q") ==
        "Dest Q PageSize=A\nDest R x=1\n", "Default line becomes Dest")
check(LpoptionsFile.demoteDefault("Default QQ a=1\n", queue: "Q") == "Default QQ a=1\n", "other queue untouched")
check(LpoptionsFile.removeEntry("Dest Q a=1\nDest R b=2\n", queue: "Q") == "Dest R b=2\n", "Dest entry removed")
check(LpoptionsFile.removeEntry("Default Q a=1\n", queue: "Q") == "Default Q\n", "Default keeps queue name")

// Printer tasks are fixed TSPL commands.
check(PrinterTask.feed.tspl(mediaTracking: "LabelGaps") == "FORMFEED\r\n", "feed command")
check(PrinterTask.selfTest.tspl(mediaTracking: "LabelGaps") == "SELFTEST\r\n", "self-test command")
// Gap and black-mark calibration are either/or, chosen by Media Tracking.
check(PrinterTask.calibrate.tspl(mediaTracking: "LabelGaps") == "GAPDETECT\r\n", "gap labels calibrate the gap sensor")
check(PrinterTask.calibrate.tspl(mediaTracking: "LabelMark") == "BLINEDETECT\r\n", "black-mark media calibrate the mark sensor")
check(PrinterTask.calibrate.tspl(mediaTracking: "Continue") == nil, "continuous media has no calibration")
check(PrinterTask.calibrate.title(mediaTracking: "LabelMark") == "Calibrate black-mark sensor", "title follows media")
check(PrinterTask.allCases.filter { $0.title(mediaTracking: "LabelGaps").hasPrefix("Calibrate") }.count == 1, "one calibration task")

// Quality samples.
let dots = QualitySamples.labelDots(ppd: ppd, pageSize: "4x6.Fullbleed")
check(dots?.width == 812 && dots?.height == 1218, "4x6 label is 812 x 1218 dots")
check(QualitySamples.labelDots(ppd: ppd, pageSize: "Custom.100x150mm") == nil, "custom size has no sample size")
check(QualitySamples.labelDots(ppd: ppd, pageSize: "2x4.Fullbleed")?.width == 406, "2x4 label width")
let strip = QualitySamples.stripImage(width: 16, height: 80)
check(strip.first == 255 && strip.last == 0, "strip runs white to black")
let sampleJob = String(decoding: QualitySamples.job(width: 812, height: 1218, media: SampleMedia(paperType: "LabelGaps", gapMM: 2, speed: 4)), as: UTF8.self)
check(sampleJob.components(separatedBy: "PRINT 1,1\r\n").count - 1 == 4, "samples print 4 labels")
check(QualitySamples.darknessLevels.allSatisfy { sampleJob.contains("DENSITY \($0)\r\n") }, "one label per darkness level")
check(sampleJob.components(separatedBy: "BITMAP ").count - 1 == 12, "3 halftone strips on each label")
check(sampleJob.contains("GAP 2 mm, 0 mm\r\n") && !sampleJob.contains("BLINE"), "samples keep gap media mode")
check(String(decoding: QualitySamples.label(width: 812, height: 1218, darkness: 8, media: SampleMedia(paperType: "LabelMark", gapMM: 3, speed: 4)), as: UTF8.self).contains("BLINE 3 mm, 0 mm"), "samples keep black-mark media mode")
for (width, height) in [(812, 1218), (406, 812), (464, 305)] {
  let text = String(decoding: QualitySamples.label(width: width, height: height, darkness: 8, media: SampleMedia()), as: UTF8.self)
  let fits = text.split(separator: "\r\n").filter { $0.hasPrefix("BITMAP ") || $0.hasPrefix("TEXT ") || $0.hasPrefix("BARCODE ") }.allSatisfy { line in
    let numbers = line.split(separator: " ", maxSplits: 1)[1].split(separator: ",").prefix(4).compactMap { Int($0) }
    guard numbers.count >= 2, numbers[0] >= 0, numbers[1] >= 0, numbers[0] < width, numbers[1] < height else { return false }
    if line.hasPrefix("BITMAP ") { return numbers[0] + numbers[2] * 8 <= width && numbers[1] + numbers[3] <= height }
    return true
  }
  check(fits, "sample layout fits a \(width) x \(height) dot label")
}

if failures > 0 { print("\(failures) check(s) failed"); exit(1) }
print("All utility checks passed")
