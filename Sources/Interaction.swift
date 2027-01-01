import AppKit

// The system does not draw status items beyond the notch. On the right
// shoulder, keep the short empty part of the menu bar visually still while
// AppKit opens its real, anchored popover. The backdrop stays in memory only.
final class BarBackdrop {
  private let panel: NSPanel
  let region: CGRect
  static func image(_ bounds: CGRect) -> CGImage? {
    guard CGPreflightScreenCaptureAccess(), let take = StatusImages.snapshot,
      bounds.height <= 64, bounds.width > 0, bounds.height > 0
    else { return nil }
    return take(
      bounds, CGWindowListOption.optionOnScreenOnly.rawValue, 0,
      CGWindowImageOption.bestResolution.rawValue)?.takeRetainedValue()
  }
  init?(curtain: StatusWindow, screen: NSScreen, edge: CGFloat, width: CGFloat) {
    guard let height = NSScreen.screens.first?.frame.height else { return nil }
    let right = curtain.rect.maxX
    let left = max(edge, floor(right - width))
    let bounds = CGRect(
      x: left, y: curtain.rect.minY, width: right - left, height: curtain.rect.height)
    guard let image = Self.image(bounds) else { return nil }
    region = bounds
    let f = NSRect(x: left, y: height - bounds.maxY, width: bounds.width, height: bounds.height)
    panel = NSPanel(
      contentRect: f, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.hidesOnDeactivate = false
    panel.ignoresMouseEvents = true
    panel.animationBehavior = .none
    panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
    panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
    let view = NSView(frame: NSRect(origin: .zero, size: f.size))
    view.wantsLayer = true
    view.layer?.contentsScale = screen.backingScaleFactor
    view.layer?.contentsGravity = .left
    view.layer?.contents = image
    panel.contentView = view
    panel.orderFrontRegardless()
    panel.displayIfNeeded()
    CATransaction.flush()
  }
  private var opening = CGRect.null
  // Expose the actual native status window, including its hit target and
  // highlighted appearance. Leave system items outside the backdrop.
  func reveal(_ rect: CGRect?, until edge: CGFloat? = nil) {
    guard let layer = panel.contentView?.layer else { return }
    let gap = rect?.intersection(region) ?? .null
    if gap == opening && edge == nil { return }
    opening = gap
    let box = CGRect(
      x: 0, y: 0, width: min(region.width, max(0, (edge ?? region.maxX) - region.minX)),
      height: region.height)
    let path = CGMutablePath()
    path.addRect(box)
    if !gap.isNull {
      let hole = CGRect(x: gap.minX - region.minX, y: 0, width: gap.width, height: region.height)
        .intersection(box)
      if !hole.isNull { path.addRect(hole) }
    }
    let mask = CAShapeLayer()
    mask.frame = layer.bounds
    mask.path = path
    mask.fillRule = .evenOdd
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.mask = mask
    CATransaction.commit()
    CATransaction.flush()
  }
  func follow(_ id: CGWindowID) {
    let windows = StatusWindow.list()
    guard let edge = windows.first(where: { $0.title == "Curtain" })?.rect.maxX else { return }
    let item = windows.first(where: { $0.id == id && $0.rendered })
    reveal(item?.rect, until: edge)
  }
  func dismiss() { panel.orderOut(nil) }
}

// For an ordinary NSMenu, use its actual accessible commands in an AppKit
// menu under the clicked icon. The applications retain ownership of actions.
final class NativeCommands: NSObject {
  var targets = [AXUIElement]()
  var budget = 1500
  func make(_ element: AXUIElement, depth: Int = 0) -> NSMenu? {
    guard depth < 5, budget > 0,
      let children = axValue(element, kAXChildrenAttribute) as? [AXUIElement],
      let original = children.first(where: { axValue($0, kAXRoleAttribute) as? String == "AXMenu" }
      ),
      let entries = axValue(original, kAXChildrenAttribute) as? [AXUIElement], !entries.isEmpty
    else { return nil }
    let menu = NSMenu()
    menu.autoenablesItems = false
    for row in entries where budget > 0 {
      budget -= 1
      guard let title = axValue(row, kAXTitleAttribute) as? String, !title.isEmpty else {
        if menu.items.last?.isSeparatorItem == false { menu.addItem(.separator()) }
        continue
      }
      let option = NSMenuItem(title: title, action: #selector(invokeCommand(_:)), keyEquivalent: "")
      option.target = self
      option.tag = targets.count
      targets.append(row)
      option.isEnabled = (axValue(row, kAXEnabledAttribute) as? Bool) ?? true
      if let mark = axValue(row, kAXMenuItemMarkCharAttribute) as? String, !mark.isEmpty {
        option.state = .on
      }
      if let submenu = make(row, depth: depth + 1) { option.submenu = submenu }
      menu.addItem(option)
    }
    if menu.items.last?.isSeparatorItem == true { menu.removeItem(at: menu.numberOfItems - 1) }
    return menu.numberOfItems == 0 ? nil : menu
  }
  @objc private func invokeCommand(_ sender: NSMenuItem) {
    guard targets.indices.contains(sender.tag) else { return }
    let element = targets[sender.tag]
    DispatchQueue.global(qos: .userInitiated).async {
      _ = AXUIElementPerformAction(element, kAXPressAction as CFString)
    }
  }
}

private final class StatusBadge: NSPanel {
  init?(item: Item, curtain: StatusWindow, screen: NSScreen) {
    guard let icon = item.icon, let height = NSScreen.screens.first?.frame.height else {
      return nil
    }
    let right = curtain.rect.maxX
    let width = min(
      icon.size.width, right - (screen.auxiliaryTopRightArea?.minX ?? screen.frame.minX))
    guard width > 16 else { return nil }
    let frame = NSRect(
      x: right - width, y: height - curtain.rect.maxY, width: width, height: curtain.rect.height)
    super.init(
      contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    isOpaque = false
    backgroundColor = .clear
    hasShadow = false
    hidesOnDeactivate = false
    animationBehavior = .none
    collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
    level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
    let view = NSImageView(frame: NSRect(origin: .zero, size: frame.size))
    view.image = icon
    view.wantsLayer = true
    view.layer?.cornerRadius = 8
    view.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.16).cgColor
    if icon.isTemplate {
      let copy = icon.copy() as! NSImage
      copy.isTemplate = false
      view.image = copy
    }
    contentView = view
    orderFrontRegardless()
  }
}

private func statusHasMenu(_ element: AXUIElement) -> Bool {
  guard let children = axValue(element, kAXChildrenAttribute) as? [AXUIElement] else {
    return false
  }
  return children.contains { axValue($0, kAXRoleAttribute) as? String == "AXMenu" }
}

final class MenuInteraction {
  weak var owner: MenuMinimal?
  let item: Item
  let anchor: NSPoint
  var task: Task<Void, Never>?
  var monitor: Any?
  var outsideClick = false
  var backdrop: BarBackdrop?
  var expanded = false

  init(owner: MenuMinimal, item: Item) {
    self.owner = owner
    self.item = item
    anchor = NSEvent.mouseLocation
  }
  func finish() {
    guard let owner, owner.interaction === self else { return }
    task?.cancel()
    if let m = monitor {
      NSEvent.removeMonitor(m)
      monitor = nil
    }
    owner.interaction = nil
    backdrop?.reveal(nil)
    if expanded { owner.fold() }
    if let background = backdrop {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { background.dismiss() }
      backdrop = nil
    }
    owner.model.interacting = false
    if owner.model.refreshRequested { owner.queueRefresh() }
  }
  func begin() {
    guard let owner else { return }
    owner.model.interacting = true
    task = Task { @MainActor [weak self] in await self?.run() }
  }
  private func live(_ id: CGWindowID) -> StatusWindow? {
    StatusWindow.list().first {
      $0.id == id && $0.title == item.key && $0.rendered && $0.rect.width < 600
    }
  }
  private func pause(_ ms: Int) async {
    try? await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
  }
  @MainActor func run() async {
    guard let owner else { return }
    defer { finish() }
    let target = item
    let rows = StatusWindow.list()
    guard let selected = rows.first(where: { $0.id == item.window && $0.title == item.key }),
      let curtain = rows.first(where: { $0.title == "Curtain" }),
      let screen = NSScreen.screens.first(where: { $0.frame.contains(anchor) }) ?? NSScreen.main
    else {
      owner.queueRefresh()
      return
    }
    let rightLimit = screen.auxiliaryTopRightArea?.minX ?? screen.frame.minX
    let expected = selected.rect.minX + curtain.rect.width - 17
    let fits = expected >= rightLimit + 6
    func alternate() async {
      let commands = NativeCommands()
      if let menu = commands.make(item.element) {
        NSApp.activate(ignoringOtherApps: true)
        // When the notch leaves no physical room for the original
        // status window, keep its last authentic image next to More.
        let badge = StatusBadge(item: item, curtain: curtain, screen: screen)
        defer { badge?.orderOut(nil) }
        let center = badge?.frame.midX ?? anchor.x
        let x = min(
          screen.visibleFrame.maxX - menu.size.width - 6,
          max(screen.visibleFrame.minX + 6, center - menu.size.width / 2))
        let y = screen.frame.maxY - curtain.rect.height - 5
        _ = withExtendedLifetime(commands) {
          menu.popUp(positioning: nil, at: NSPoint(x: x, y: y), in: nil)
        }
        return
      }
      if item.domain == "com.apple.Spotlight" {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/CoreServices/Spotlight.app"))
        return
      }
      // No safe on-screen anchor. Open the owning app without changing its layout.
      if let app = NSRunningApplication.runningApplications(withBundleIdentifier: item.domain)
        .first,
        app.activationPolicy == .regular, let url = app.bundleURL
      {
        NSWorkspace.shared.open(url)
      } else {
        _ = await Task.detached(priority: .userInitiated) { pressExtra(target) }.value
      }
      return
    }
    if !selected.rendered
      && (!fits || (expected < rightLimit + 48 && statusHasMenu(target.element)))
    {
      await alternate()
      return
    }
    if !selected.rendered {
      let hiddenWidth = rows.filter { $0.rect.maxX <= curtain.rect.minX + 1 && $0.rect.width < 600 }
        .reduce(CGFloat(17)) { $0 + $1.rect.width }
      backdrop = BarBackdrop(curtain: curtain, screen: screen, edge: rightLimit, width: hiddenWidth)
      await pause(18)
      guard !Task.isCancelled else { return }
      expanded = true
      owner.curtain.length = 1
      for _ in 0..<18 {
        await pause(16)
        if Task.isCancelled { return }
        if live(item.window) != nil { break }
      }

    }
    guard !Task.isCancelled else { return }
    guard let visible = live(target.window) else {
      if expanded {
        owner.fold()
        expanded = false
      }
      await alternate()
      return
    }
    guard
      let pid = NSRunningApplication.runningApplications(withBundleIdentifier: target.domain).first?
        .processIdentifier
    else { return }
    backdrop?.reveal(visible.rect)
    if expanded { owner.model.updateImages() }
    let existing = Set(popups(pid).keys)
    let active = target
    _ = await Task.detached(priority: .userInitiated) { pressExtra(active) }.value
    if Task.isCancelled { return }
    monitor = NSEvent.addGlobalMonitorForEvents(matching: [
      .leftMouseDown, .rightMouseDown, .keyDown,
    ]) { [weak self] e in
      guard let self else { return }
      if e.type == .keyDown {
        if e.keyCode == 53 { self.outsideClick = true }
      } else {
        let p = e.cgEvent?.location ?? .zero
        if !self.popups(pid).values.contains(where: { $0.insetBy(dx: -10, dy: -10).contains(p) }) {
          self.outsideClick = true
        }
      }
    }
    var seen = false
    var empty = 0
    var trackingMenu = false
    var hadWindow = false
    var tick = 0
    while !Task.isCancelled {
      defer { tick += 1 }
      await pause(tick < 8 ? 100 : 260)
      guard !Task.isCancelled else { return }
      if tick < 6 || tick % 4 == 0 { backdrop?.follow(target.window) }
      let new = popups(pid).filter { !existing.contains($0.key) }
      if !new.isEmpty {
        empty = 0
        hadWindow = true
        seen = true
      } else {
        empty += 1
        if outsideClick || (hadWindow && empty >= 2) { break }
        if hadWindow { continue }
        if trackingMenu || (!seen && tick >= 5) || (seen && empty >= 2) {
          let isOpen = await Task.detached { statusMenuOpen(active.element) }.value
          if isOpen {
            trackingMenu = true
            seen = true
            empty = 0
          } else if seen || tick > 16 {
            break
          }
        }
      }
    }
  }
  private func popups(_ pid: pid_t) -> [UInt32: CGRect] {
    let control = NSRunningApplication.runningApplications(withBundleIdentifier: ccID).first?
      .processIdentifier
    let rows =
      CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0)
      as? [[String: Any]] ?? []
    var result = [UInt32: CGRect]()
    for row in rows {
      guard let owner = row["kCGWindowOwnerPID"] as? Int32, owner == pid || owner == control,
        let id = row["kCGWindowNumber"] as? UInt32,
        let bounds = row["kCGWindowBounds"] as? [String: Double],
        let x = bounds["X"], let y = bounds["Y"], let width = bounds["Width"],
        let height = bounds["Height"], height > 46, width > 60
      else { continue }
      result[id] = CGRect(x: x, y: y, width: width, height: height)
    }
    return result
  }
}
