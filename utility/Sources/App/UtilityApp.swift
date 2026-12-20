import AppKit
import SwiftUI

@main
struct UtilityApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

  var body: some Scene {
    Window("4B-2054N Utility", id: "main") {
      ContentView()
        .frame(minWidth: 480, minHeight: 560)
    }
    .windowResizability(.contentSize)
  }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@MainActor
final class Model: ObservableObject {
  @Published var queues: [String] = []
  @Published var queue: String = "" { didSet { if queue != oldValue { load() } } }
  @Published var groups: [PPDGroup] = []
  @Published var ppd = ""
  @Published var saved: [String: String] = [:]
  @Published var edited: [String: String] = [:]
  @Published var message: String?
  @Published var isError = false
  @Published var pendingTask: PrinterTask?

  var hasChanges: Bool { changes.isEmpty == false }

  /// The Media Tracking choice shown in the window, saved or not.
  var mediaTracking: String { edited["PaperType"] ?? "LabelGaps" }

  /// The TSPL to send for a task, using the settings shown in the window.
  /// Nil when the task does not apply.
  func payload(for task: PrinterTask) -> Data? {
    guard task == .qualitySamples else { return task.tspl(mediaTracking: mediaTracking).map { Data($0.utf8) } }
    guard let dots = QualitySamples.labelDots(ppd: ppd, pageSize: edited["PageSize"] ?? "") else { return nil }
    let media = SampleMedia(
      paperType: mediaTracking, gapMM: Int(edited["GapsHeight"] ?? "") ?? 3, speed: Int(edited["PrintSpeed"] ?? "") ?? 4)
    return QualitySamples.job(width: dots.width, height: dots.height, media: media)
  }

  func detail(for task: PrinterTask) -> String {
    let text = task.detail(mediaTracking: mediaTracking)
    if task == .qualitySamples && payload(for: task) == nil {
      return text + " Choose a standard page size to print them."
    }
    return text
  }

  var changes: [String: String] {
    edited.filter { saved[$0.key] != $0.value }
  }

  func refreshQueues() {
    queues = CUPS.driverQueues()
    if !queues.contains(queue) { queue = queues.first ?? "" }
  }

  func load() {
    groups = []; saved = [:]; edited = [:]; ppd = ""
    guard !queue.isEmpty else { return }
    do {
      ppd = try CUPS.ppdText(for: queue)
      groups = PPDParser.parse(ppd)
      var current = try CUPS.currentChoices(for: queue)
      for option in groups.flatMap(\.options) where current[option.keyword] == nil {
        current[option.keyword] = option.defaultChoice
      }
      saved = current
      edited = current
    } catch {
      show(error)
    }
  }

  func saveForMe() {
    let pending = changes
    do {
      try CUPS.saveUserDefaults(queue: queue, choices: pending)
      load()
      show("Saved \(pending.count) setting(s) as your defaults for \(queue).")
    } catch { show(error) }
  }

  func saveForAllUsers() {
    let pending = changes
    do {
      try CUPS.saveSystemDefaults(queue: queue, choices: pending)
      load()
      show("Saved \(pending.count) setting(s) as the defaults for all users of \(queue).")
    } catch { show(error) }
  }

  func resetMine() {
    do {
      try CUPS.clearUserDefaults(queue: queue)
      load()
      show("Removed your own defaults. The queue defaults apply again.")
    } catch { show(error) }
  }

  func run(_ task: PrinterTask) {
    do {
      guard let payload = payload(for: task) else { throw CommandError.failed(detail(for: task)) }
      try CUPS.sendRaw(payload, title: task.title(mediaTracking: mediaTracking), queue: queue)
      show("Sent: \(task.title(mediaTracking: mediaTracking)).")
    } catch { show(error) }
  }

  private func show(_ text: String) { message = text; isError = false }
  private func show(_ error: Error) { message = error.localizedDescription; isError = true }
}

struct ContentView: View {
  @StateObject private var model = Model()

  var body: some View {
    VStack(spacing: 0) {
      Form {
        Section {
          if model.queues.isEmpty {
            Text("No printer queue uses the 4B-2054N Open Driver. Add the printer in System Settings → Printers & Scanners first.")
              .foregroundStyle(.secondary)
          } else {
            Picker("Printer", selection: $model.queue) {
              ForEach(model.queues, id: \.self) { Text($0).tag($0) }
            }
          }
        }

        ForEach(model.groups, id: \.label) { group in
          Section(group.label) {
            ForEach(group.options, id: \.keyword) { option in
              optionRow(option)
            }
          }
        }

        if !model.queue.isEmpty {
          Section {
            ForEach(PrinterTask.allCases) { task in
              HStack {
                VStack(alignment: .leading) {
                  Text(task.title(mediaTracking: model.mediaTracking))
                  Text(model.detail(for: task)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Run…") { model.pendingTask = task }
                  .disabled(model.payload(for: task) == nil)
              }
            }
          } header: {
            Text("Printer tasks")
          } footer: {
            Text("Tasks feed or print labels as soon as you confirm.")
          }
        }
      }
      .formStyle(.grouped)

      Divider()
      footer.padding(12)
    }
    .onAppear { model.refreshQueues() }
    .confirmationDialog(
      model.pendingTask?.title(mediaTracking: model.mediaTracking) ?? "",
      isPresented: Binding(get: { model.pendingTask != nil }, set: { if !$0 { model.pendingTask = nil } })
    ) {
      Button("Run") { if let task = model.pendingTask { model.run(task) } }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(model.pendingTask.map { "\(model.detail(for: $0)) This uses media on \(model.queue)." } ?? "")
    }
  }

  @ViewBuilder
  private func optionRow(_ option: PPDOption) -> some View {
    let binding = Binding<String>(
      get: { model.edited[option.keyword] ?? option.defaultChoice },
      set: { model.edited[option.keyword] = $0 })
    if option.isBoolean {
      Toggle(option.label, isOn: Binding(
        get: { binding.wrappedValue == "True" },
        set: { binding.wrappedValue = $0 ? "True" : "False" }))
    } else {
      Picker(option.label, selection: binding) {
        ForEach(option.choices, id: \.keyword) { Text($0.label).tag($0.keyword) }
        if let current = model.edited[option.keyword], !option.choices.contains(where: { $0.keyword == current }) {
          Text(current).tag(current)
        }
      }
    }
  }

  private var footer: some View {
    VStack(alignment: .leading, spacing: 8) {
      if let message = model.message {
        Text(message)
          .font(.callout)
          .foregroundStyle(model.isError ? .red : .secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      HStack {
        Button("Reset My Defaults") { model.resetMine() }
          .disabled(model.queue.isEmpty)
        Spacer()
        Button("Revert") { model.load() }
          .disabled(!model.hasChanges)
        Button("Save for All Users…") { model.saveForAllUsers() }
          .disabled(!model.hasChanges)
        Button("Save for Me") { model.saveForMe() }
          .keyboardShortcut(.defaultAction)
          .disabled(!model.hasChanges)
      }
    }
  }
}
