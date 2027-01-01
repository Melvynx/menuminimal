import AppKit
import ApplicationServices
import SwiftUI

let posKey = "NSStatusItem Preferred Position "
let ccID = "com.apple.controlcenter"
let clockID = "net.fostersdownunder.Menu-World-Time"
let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
  "Library/Application Support/MenuMinimal")
#if PERSONAL
  let initial = [
    clockID, "com.sids.DisplayBuddy-setapp", "com.getcleanshot.app-setapp",
    "com.macpaw.CleanMyMac-setapp.Menu", ccID,
  ]
#endif
let helperNames = [
  ccID: "Batterie", clockID: "Horloges", "com.macpaw.CleanMyMac-setapp.Menu": "CleanMyMac",
  "com.apple.systemuiserver": "Siri", "com.apple.TextInputMenuAgent": "Clavier",
  "com.setapp.DesktopClient.SetappLauncher": "Setapp",
  "com.postgresapp.Postgres2MenuHelper": "Postgres",
  "fr.madrau.switchresx.daemon": "SwitchResX", "com.electron.dockerdesktop": "Docker",
]
struct Item: Identifiable {
  let domain: String
  let name: String
  let key: String
  let position: Double
  var icon: NSImage?
  let window: CGWindowID
  let element: AXUIElement
  var ordinal = 1
  var id: String { domain + "|" + key + (ordinal == 1 ? "" : "#" + String(ordinal)) }
  var token: String { key == "Item-0" || domain == ccID ? domain : id }
}
func positions(_ id: String) -> [String: Double] {
  let values = (UserDefaults.standard.persistentDomain(forName: id) ?? [:])
  var result = [String: Double]()
  for (key, value) in values where key.hasPrefix(posKey) {
    if let n = value as? NSNumber, n.doubleValue > 0 {
      result[String(key.dropFirst(posKey.count))] = n.doubleValue
    }
  }
  if result.isEmpty, let p = [clockID: 160.0, "ru.keepcoder.Telegram": 575.0][id] {
    result["Item-0"] = UserDefaults.standard.object(forKey: "position-" + id) as? Double ?? p
  }
  return result
}
func defaultsWrite(_ item: Item, _ value: Double) throws {
  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
  process.arguments = ["write", item.domain, posKey + item.key, "-float", String(value)]
  try process.run()
  process.waitUntilExit()
  if process.terminationStatus != 0 { throw CocoaError(.fileWriteNoPermission) }
  if item.domain == clockID || item.domain == "ru.keepcoder.Telegram" {
    UserDefaults.standard.set(value, forKey: "position-" + item.domain)
  }
}
func reloadBar() {
  for app in NSRunningApplication.runningApplications(withBundleIdentifier: ccID) {
    kill(app.processIdentifier, SIGTERM)
  }
}

final class Model: ObservableObject {
  @Published var top = [Item]()
  @Published var extra = [Item]()
  @Published var fixedControls = [NSImage]()
  var lastSeen = Set<CGWindowID>()
  @Published var scanning = false
  @Published var dirty = false
  @Published var error = ""
  @Published var access = AXIsProcessTrusted()
  @Published var size =
    UserDefaults.standard.integer(forKey: "iconSize") == 0
    ? 23 : UserDefaults.standard.integer(forKey: "iconSize")
  {
    didSet {
      UserDefaults.standard.set(size, forKey: "iconSize")
      onPixels?()
    }
  }
  var dragged: String?
  var savedTop = [Item](), savedExtra = [Item]()
  @Published var screenAccess = CGPreflightScreenCaptureAccess()
  private var retries = 0
  var interacting = false
  var updatingImages = false
  var onPixels: (() -> Void)?
  var onChange: (() -> Void)?
  var refreshRequested = false
  var all: [Item] { top + extra }
  func refresh(retry: Bool = false) {
    if !retry { retries = 0 }
    access = AXIsProcessTrusted()
    guard !interacting, !dirty, !scanning, dragged == nil else {
      refreshRequested = true
      return
    }
    scanning = true
    refreshRequested = false
    screenAccess = CGPreflightScreenCaptureAccess()
    DispatchQueue.global(qos: .userInitiated).async {
      let result = statusInventory()
      let windows = StatusWindow.list()
      let controls = previewControls(windows)
      let known = Set(windows.map(\.id))
      DispatchQueue.main.async { [self] in
        scanning = false
        guard let (fixed, lower) = result else {
          if retries < 3 {
            retries += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { self.refresh(retry: true) }
          } else if access && screenAccess && all.isEmpty {
            error = "La barre n’est pas encore prête. Clique sur Actualiser."
            onChange?()
          }
          return
        }
        retries = 0
        error = ""
        lastSeen = known
        fixedControls = controls
        let order = UserDefaults.standard.stringArray(forKey: "lowerOrder") ?? []
        let others = lower.sorted {
          (order.firstIndex(of: $0.id) ?? Int.max) < (order.firstIndex(of: $1.id) ?? Int.max)
        }
        if !interacting && !dirty && dragged == nil {
          if UserDefaults.standard.stringArray(forKey: "firstRow") == nil
            && !(fixed + lower).isEmpty
          {
            UserDefaults.standard.set(fixed.map(\.id), forKey: "firstRow")
          }
          top = fixed
          extra = others
          savedTop = top
          savedExtra = extra
        }
        onChange?()
        if refreshRequested && !dirty { refresh() }
      }
    }
  }
  func updateImages() {
    guard !updatingImages, !scanning, dragged == nil, screenAccess else { return }
    let items = all
    updatingImages = true
    DispatchQueue.global(qos: .utility).async {
      let windows = StatusWindow.list()
      let map = Dictionary(uniqueKeysWithValues: windows.map { ($0.id, $0) })
      let barIDs = Set(windows.map(\.id))
      let controls = previewControls(windows)
      var changed = [String: NSImage]()
      for item in items {
        guard let win = map[item.window], win.title == item.key, win.rendered,
          let image = StatusImages.image(win, id: item.id)
        else { continue }
        if image.tiffRepresentation != item.icon?.tiffRepresentation { changed[item.id] = image }
      }
      DispatchQueue.main.async { [self, changed] in
        updatingImages = false
        guard !scanning, Set(items.map(\.window)) == Set(all.map(\.window)) else { return }
        if barIDs != lastSeen && !dirty && !items.isEmpty {
          lastSeen = barIDs
          refresh()
          return
        }
        if controls.map({ $0.tiffRepresentation }) != fixedControls.map({ $0.tiffRepresentation }) {
          fixedControls = controls
        }
        guard !changed.isEmpty else { return }
        func update(_ item: Item) -> Item {
          var copy = item
          if let image = changed[item.id] { copy.icon = image }
          return copy
        }
        top = top.map(update)
        extra = extra.map(update)
        savedTop = savedTop.map(update)
        savedExtra = savedExtra.map(update)
        onPixels?()
      }
    }
  }
  func move(_ id: String, toTop: Bool, before: String? = nil) {
    guard id != before, let item = all.first(where: { $0.id == id }) else { return }
    var a = top.filter { $0.id != id }
    var b = extra.filter { $0.id != id }
    if toTop {
      a.insert(item, at: a.firstIndex(where: { $0.id == before }) ?? a.count)
    } else {
      b.insert(item, at: b.firstIndex(where: { $0.id == before }) ?? b.count)
    }
    top = a
    extra = b
    changed()
  }
  func step(_ item: Item, right: Bool) {
    let t = top.contains { $0.id == item.id }
    let row = t ? top : extra
    guard let n = row.firstIndex(where: { $0.id == item.id }),
      row.indices.contains(n + (right ? 1 : -1))
    else { return }
    let target = n + (right ? 2 : -1)
    move(item.id, toTop: t, before: row.indices.contains(target) ? row[target].id : nil)
  }
  func changed() {
    onPixels?()
    dirty = top.map(\.id) != savedTop.map(\.id) || extra.map(\.id) != savedExtra.map(\.id)
  }
  func cancel() {
    top = savedTop
    extra = savedExtra
    dirty = false
    error = ""
    onPixels?()
    if refreshRequested { refresh() }
  }
  func reset() {
    let items = all
    #if PERSONAL
      top = initial.compactMap { id in items.first { $0.domain == id } }
      extra = items.filter { !initial.contains($0.domain) }.sorted { $0.position > $1.position }
    #else
      let ids = UserDefaults.standard.stringArray(forKey: "firstRow") ?? []
      top = ids.compactMap { id in items.first { $0.id == id } }
      extra = items.filter { !ids.contains($0.id) }.sorted { $0.position > $1.position }
    #endif
    changed()
  }
  func apply() {
    guard dirty && !scanning && !interacting else { return }
    error = ""
    var changes = [(Item, Double)]()
    if top.map(\.id) != savedTop.map(\.id) {
      if (top + savedTop).contains(where: { $0.ordinal > 1 }) {
        error =
          "macOS donne le même identifiant à deux icônes de cette app. Déplace-les avec ⌘ dans la barre."
        return
      }
      for (i, item) in top.reversed().enumerated() {
        changes.append((item, 15 + 149 * Double(i) / Double(max(1, top.count - 1))))
      }
      for item in extra where savedTop.contains(where: { $0.id == item.id }) {
        changes.append(
          (
            item,
            2000 + Double(savedTop.firstIndex(where: { $0.id == item.id }) ?? 0)
              + Double.random(in: 0.01...0.9)
          ))
      }
    }
    let file = home.appendingPathComponent("original-positions.plist")
    var undo = [String: Double]()
    var applied = [Item]()
    do {
      if FileManager.default.fileExists(atPath: file.path) {
        undo = try PropertyListDecoder().decode([String: Double].self, from: Data(contentsOf: file))
      }
      for (item, _) in changes where undo[item.id] == nil { undo[item.id] = item.position }
      if !changes.isEmpty {
        try PropertyListEncoder().encode(undo).write(to: file, options: .atomic)
      }
      for (item, p) in changes {
        try defaultsWrite(item, p)
        applied.append(item)
      }
    } catch {
      for item in applied { try? defaultsWrite(item, item.position) }
      self.error = "Enregistrement impossible. Les positions précédentes ont été conservées."
      return
    }
    let old = UserDefaults.standard.stringArray(forKey: "lowerOrder") ?? []
    UserDefaults.standard.set(
      extra.map(\.id) + old.filter { id in !all.contains { $0.id == id } }, forKey: "lowerOrder")
    dirty = false
    savedTop = top
    savedExtra = extra
    if !changes.isEmpty {
      scanning = true
      reloadBar()
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [self] in
        scanning = false
        refresh()
      }
    } else {
      onChange?()
    }
  }
}
