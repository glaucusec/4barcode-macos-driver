import Foundation

// Minimal test runner: no XCTest, because Command Line Tools may not include
// it. Exits non-zero when a check fails.
var failures = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String, line: Int = #line) {
  if condition() { print("ok   \(name)") } else { print("FAIL \(name) (line \(line))"); failures += 1 }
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
check(PrinterTask.allCases.count == 3, "one calibration task")

if failures > 0 { print("\(failures) check(s) failed"); exit(1) }
print("All utility checks passed")
