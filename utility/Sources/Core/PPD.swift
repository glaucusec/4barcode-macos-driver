import Foundation

/// One choice of a PPD option, for example `LabelGaps` / "Labels with gaps".
struct PPDChoice: Equatable, Hashable {
  let keyword: String
  let label: String
}

/// One user-visible PPD option (an `*OpenUI` block).
struct PPDOption: Equatable {
  let keyword: String
  let label: String
  let isBoolean: Bool
  let defaultChoice: String
  let choices: [PPDChoice]

  func label(for choice: String) -> String {
    choices.first { $0.keyword == choice }?.label ?? choice
  }
}

/// A group of options (`*OpenGroup`). Options outside any group go in "General".
struct PPDGroup: Equatable {
  let label: String
  var options: [PPDOption]
}

enum PPDParser {
  /// Options that the utility does not show: PageRegion duplicates PageSize,
  /// and Resolution has a single fixed value.
  static let hiddenOptions: Set<String> = ["PageRegion", "Resolution"]

  /// Parses the option structure of a PPD file. It reads only the UI blocks,
  /// so unknown keywords are ignored.
  static func parse(_ text: String) -> [PPDGroup] {
    var groups: [PPDGroup] = [PPDGroup(label: "General", options: [])]
    var currentGroup = 0
    var openKeyword: String?
    var openLabel = ""
    var openBoolean = false
    var defaults: [String: String] = [:]
    var choices: [PPDChoice] = []

    for rawLine in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      let line = rawLine.trimmingCharacters(in: .whitespaces)
      guard line.hasPrefix("*"), !line.hasPrefix("*%") else { continue }

      if line.hasPrefix("*OpenGroup:") {
        let value = String(line.dropFirst("*OpenGroup:".count)).trimmingCharacters(in: .whitespaces)
        groups.append(PPDGroup(label: translation(value), options: []))
        currentGroup = groups.count - 1
      } else if line.hasPrefix("*CloseGroup:") {
        currentGroup = 0
      } else if line.hasPrefix("*OpenUI ") {
        // *OpenUI *Keyword/Label: PickOne
        let body = line.dropFirst("*OpenUI ".count)
        guard let colon = body.lastIndex(of: ":") else { continue }
        var name = String(body[..<colon]).trimmingCharacters(in: .whitespaces)
        if name.hasPrefix("*") { name.removeFirst() }
        let type = body[body.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        let parts = name.split(separator: "/", maxSplits: 1).map(String.init)
        openKeyword = parts[0]
        openLabel = parts.count > 1 ? parts[1] : parts[0]
        openBoolean = type == "Boolean"
        choices = []
      } else if line.hasPrefix("*CloseUI:") {
        if let keyword = openKeyword, !hiddenOptions.contains(keyword), !choices.isEmpty {
          let option = PPDOption(
            keyword: keyword, label: openLabel, isBoolean: openBoolean,
            defaultChoice: defaults[keyword] ?? choices[0].keyword, choices: choices)
          groups[currentGroup].options.append(option)
        }
        openKeyword = nil
      } else if line.hasPrefix("*Default") {
        // *DefaultKeyword: value
        let body = line.dropFirst("*Default".count)
        guard let colon = body.firstIndex(of: ":") else { continue }
        let keyword = String(body[..<colon])
        let value = body[body.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        defaults[keyword] = value
      } else if let keyword = openKeyword, line.hasPrefix("*\(keyword) ") {
        // *Keyword choice/Label: "code"
        let body = line.dropFirst(keyword.count + 2)
        guard let colon = body.firstIndex(of: ":") else { continue }
        let name = String(body[..<colon]).trimmingCharacters(in: .whitespaces)
        let parts = name.split(separator: "/", maxSplits: 1).map(String.init)
        choices.append(PPDChoice(keyword: parts[0], label: parts.count > 1 ? parts[1] : parts[0]))
      }
    }
    return groups.filter { !$0.options.isEmpty }
  }

  private static func translation(_ value: String) -> String {
    let parts = value.split(separator: "/", maxSplits: 1)
    return String(parts.count > 1 ? parts[1] : parts[0])
  }

  /// Reads the model name, to recognise queues that use this driver.
  static func modelName(_ text: String) -> String? {
    for rawLine in text.split(whereSeparator: \.isNewline) where rawLine.hasPrefix("*ModelName:") {
      return rawLine.dropFirst("*ModelName:".count)
        .trimmingCharacters(in: .whitespaces)
        .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }
    return nil
  }
}

/// Parses `lpoptions -p QUEUE -l` output. Each line is
/// `Keyword/Label: choice *current choice`. Returns keyword -> current choice.
enum LpoptionsParser {
  static func currentChoices(_ text: String) -> [String: String] {
    var result: [String: String] = [:]
    for line in text.split(whereSeparator: \.isNewline) {
      guard let colon = line.firstIndex(of: ":") else { continue }
      let keyword = line[..<colon].split(separator: "/", maxSplits: 1)[0]
      for token in line[line.index(after: colon)...].split(separator: " ") where token.hasPrefix("*") {
        result[String(keyword)] = String(token.dropFirst())
      }
    }
    return result
  }
}

/// Values that are safe to pass to lpoptions, lpadmin and lp: CUPS queue
/// names and PPD keywords use only these characters.
enum SafeToken {
  static func isValid(_ value: String) -> Bool {
    !value.isEmpty && value.count <= 127 &&
      value.unicodeScalars.allSatisfy {
        CharacterSet.alphanumerics.contains($0) && $0.isASCII || "._-@".unicodeScalars.contains($0)
      }
  }
}
