import Foundation

struct CommandResult {
  let status: Int32
  let output: String
  let error: String
}

enum CommandError: LocalizedError {
  case failed(String)
  case invalidValue(String)

  var errorDescription: String? {
    switch self {
    case .failed(let message): return message
    case .invalidValue(let value): return "Refused an unsafe value: \(value)"
    }
  }
}

/// Runs a command directly, without a shell.
func runCommand(_ path: String, _ arguments: [String], input: Data? = nil) throws -> CommandResult {
  let process = Process()
  process.executableURL = URL(fileURLWithPath: path)
  process.arguments = arguments
  let out = Pipe(), err = Pipe(), inPipe = Pipe()
  process.standardOutput = out
  process.standardError = err
  if input != nil { process.standardInput = inPipe }
  try process.run()
  if let input {
    inPipe.fileHandleForWriting.write(input)
    try inPipe.fileHandleForWriting.close()
  }
  let outData = out.fileHandleForReading.readDataToEndOfFile()
  let errData = err.fileHandleForReading.readDataToEndOfFile()
  process.waitUntilExit()
  return CommandResult(
    status: process.terminationStatus,
    output: String(decoding: outData, as: UTF8.self),
    error: String(decoding: errData, as: UTF8.self))
}

/// TSPL maintenance commands, sent as raw jobs through the queue so they work
/// over USB and over the network.
///
/// There is one calibration task. It follows the queue's Media Tracking
/// (PaperType) setting, because gap and black-mark calibration are either/or:
/// calibrating the wrong sensor leaves the printer in the wrong media mode.
enum PrinterTask: String, CaseIterable, Identifiable {
  case feed, calibrate, selfTest, qualitySamples

  var id: String { rawValue }

  func title(mediaTracking: String) -> String {
    switch self {
    case .feed: return "Feed one label"
    case .calibrate:
      switch mediaTracking {
      case "LabelMark": return "Calibrate black-mark sensor"
      case "Continue": return "Calibrate media sensor"
      default: return "Calibrate gap sensor"
      }
    case .selfTest: return "Print self-test"
    case .qualitySamples: return "Print quality samples (4 labels)"
    }
  }

  func detail(mediaTracking: String) -> String {
    switch self {
    case .feed: return "Advances the media by one label."
    case .calibrate:
      switch mediaTracking {
      case "LabelMark":
        return "Media Tracking is set to black marks. Feeds a few labels to measure the marks."
      case "Continue":
        return "Continuous media needs no calibration. Set Media Tracking to gaps or black marks to calibrate."
      default:
        return "Media Tracking is set to gaps. Feeds a few labels to measure the gap between labels."
      }
    case .selfTest: return "Prints the printer's configuration page."
    case .qualitySamples:
      return "Prints one label at each darkness: 4, 8, 12 and 15. Each label shows the Threshold, "
        + "Ordered and Floyd-Steinberg halftones side by side."
    }
  }

  /// The TSPL command, or nil when the task does not apply to this media.
  /// Quality samples are binary, built by QualitySamples, so they are nil here.
  func tspl(mediaTracking: String) -> String? {
    switch self {
    case .feed: return "FORMFEED\r\n"
    case .calibrate:
      switch mediaTracking {
      case "LabelMark": return "BLINEDETECT\r\n"
      case "Continue": return nil
      default: return "GAPDETECT\r\n"
      }
    case .selfTest: return "SELFTEST\r\n"
    case .qualitySamples: return nil
    }
  }
}

enum CUPS {
  static let driverModelName = "4B-2054N Open Driver"
  static let ppdDirectory = "/etc/cups/ppd"

  /// Queues whose PPD comes from this driver.
  static func driverQueues() -> [String] {
    guard let result = try? runCommand("/usr/bin/lpstat", ["-e"]), result.status == 0 else { return [] }
    return result.output.split(whereSeparator: \.isNewline).map(String.init).filter { queue in
      guard SafeToken.isValid(queue), let text = try? ppdText(for: queue) else { return false }
      return PPDParser.modelName(text)?.hasPrefix(driverModelName) == true
    }.sorted()
  }

  static func ppdText(for queue: String) throws -> String {
    guard SafeToken.isValid(queue) else { throw CommandError.invalidValue(queue) }
    let url = URL(fileURLWithPath: ppdDirectory).appendingPathComponent("\(queue).ppd")
    let data = try Data(contentsOf: url)
    return String(decoding: data, as: UTF8.self)
  }

  /// Current choices for this user: queue defaults plus the user's own.
  static func currentChoices(for queue: String) throws -> [String: String] {
    guard SafeToken.isValid(queue) else { throw CommandError.invalidValue(queue) }
    let result = try runCommand("/usr/bin/lpoptions", ["-p", queue, "-l"])
    guard result.status == 0 else { throw CommandError.failed(result.error) }
    return LpoptionsParser.currentChoices(result.output)
  }

  static func optionArguments(_ choices: [String: String]) throws -> [String] {
    var arguments: [String] = []
    for (keyword, choice) in choices.sorted(by: { $0.key < $1.key }) {
      guard SafeToken.isValid(keyword), SafeToken.isValid(choice) else {
        throw CommandError.invalidValue("\(keyword)=\(choice)")
      }
      arguments += ["-o", "\(keyword)=\(choice)"]
    }
    return arguments
  }

  /// Saves defaults for the current user in ~/.cups/lpoptions.
  static func saveUserDefaults(queue: String, choices: [String: String]) throws {
    guard SafeToken.isValid(queue) else { throw CommandError.invalidValue(queue) }
    let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cups/lpoptions")
    let before = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    let result = try runCommand("/usr/bin/lpoptions", ["-p", queue] + optionArguments(choices))
    guard result.status == 0 else { throw CommandError.failed(result.error) }
    // lpoptions marks the queue as the user's default printer when it is the
    // current system default. Saving print options must not change the
    // default printer, so keep it as a plain destination entry.
    if !before.split(whereSeparator: \.isNewline).contains(where: { $0.hasPrefix("Default ") }),
       let after = try? String(contentsOf: file, encoding: .utf8) {
      let fixed = LpoptionsFile.demoteDefault(after, queue: queue)
      if fixed != after { try fixed.write(to: file, atomically: true, encoding: .utf8) }
    }
  }

  /// Removes the current user's own defaults for the queue.
  static func clearUserDefaults(queue: String) throws {
    guard SafeToken.isValid(queue) else { throw CommandError.invalidValue(queue) }
    let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cups/lpoptions")
    guard let text = try? String(contentsOf: file, encoding: .utf8) else { return }
    let fixed = LpoptionsFile.removeEntry(text, queue: queue)
    if fixed != text { try fixed.write(to: file, atomically: true, encoding: .utf8) }
  }

  /// The lpadmin command that saves defaults for all users. It needs an
  /// administrator password, so the app runs it through macOS's own prompt.
  static func systemDefaultsCommand(queue: String, choices: [String: String]) throws -> String {
    guard SafeToken.isValid(queue) else { throw CommandError.invalidValue(queue) }
    // Every value is checked by SafeToken, so single quotes are enough.
    let options = try optionArguments(choices).map { "'\($0)'" }.joined(separator: " ")
    return "/usr/sbin/lpadmin -p '\(queue)' \(options)"
  }

  static func saveSystemDefaults(queue: String, choices: [String: String]) throws {
    let command = try systemDefaultsCommand(queue: queue, choices: choices)
    let script = "do shell script \"\(command)\" with administrator privileges"
    var error: NSDictionary?
    guard let appleScript = NSAppleScript(source: script) else {
      throw CommandError.failed("Could not prepare the administrator prompt.")
    }
    appleScript.executeAndReturnError(&error)
    if let error {
      let message = error[NSAppleScript.errorMessage] as? String ?? "The command failed."
      throw CommandError.failed(message)
    }
  }

  /// Sends a TSPL maintenance command as a raw job.
  /// Sends TSPL as a raw job. The title is the job name shown in the queue.
  static func sendRaw(_ payload: Data, title: String, queue: String) throws {
    guard SafeToken.isValid(queue) else { throw CommandError.invalidValue(queue) }
    let result = try runCommand(
      "/usr/bin/lp", ["-d", queue, "-o", "raw", "-t", "4BARCODE utility: \(title)"], input: payload)
    guard result.status == 0 else { throw CommandError.failed(result.error) }
  }
}

/// Edits ~/.cups/lpoptions text. Lines are `Dest NAME options...` or
/// `Default NAME options...`.
enum LpoptionsFile {
  static func demoteDefault(_ text: String, queue: String) -> String {
    rewrite(text) { line in
      line.hasPrefix("Default \(queue) ") || line == "Default \(queue)"
        ? "Dest" + line.dropFirst("Default".count) : line
    }
  }

  /// Removes the user's options for the queue. A `Default` line keeps its
  /// queue name, so the user's default printer does not change.
  static func removeEntry(_ text: String, queue: String) -> String {
    rewrite(text) { line in
      if line == "Dest \(queue)" || line.hasPrefix("Dest \(queue) ") { return nil }
      if line.hasPrefix("Default \(queue) ") { return "Default \(queue)" }
      return line
    }
  }

  private static func rewrite(_ text: String, _ transform: (String) -> String?) -> String {
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    var result = lines.compactMap(transform)
    if text.hasSuffix("\n"), result.last != "" { result.append("") }
    return result.joined(separator: "\n")
  }
}
