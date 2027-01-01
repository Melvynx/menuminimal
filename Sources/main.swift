import AppKit
import ApplicationServices
import SwiftUI

func axValue(_ el: AXUIElement, _ key: String) -> CFTypeRef? {
  var value: CFTypeRef?
  guard AXUIElementCopyAttributeValue(el, key as CFString, &value) == .success else { return nil }
  return value
}
final class FloatingStrip: NSPanel {
  override var canBecomeKey: Bool { false }
}
final class MenuMinimal: NSObject, NSApplicationDelegate, NSWindowDelegate, NSToolbarDelegate {
  let model = Model()
  var curtain: NSStatusItem!
  var button: NSStatusItem!
  var window: NSWindow?
  var strip: FloatingStrip?
  var outside: Any?
  var local: Any?
  var timeout: Timer?
  var refreshWork: DispatchWorkItem?

  var pendingPreview = false
  var sleeping = false
  var interaction: MenuInteraction?
  func applicationDidFinishLaunching(_ note: Notification) {
    do {
      try FileManager.default.createDirectory(
        at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      try FileManager.default.createDirectory(
        at: home.appendingPathComponent("Icons"), withIntermediateDirectories: true)
    } catch { model.error = "Impossible de créer le dossier des icônes." }
    let defaults = UserDefaults.standard
    defaults.set(175.0, forKey: posKey + "Curtain")
    defaults.set(170.0, forKey: posKey + "More")
    button = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    button.autosaveName = "More"
    let icon = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: "Autres icônes")
    icon?.isTemplate = true
    button.button?.image = icon?.withSymbolConfiguration(.init(pointSize: 15, weight: .bold))
    button.button?.toolTip =
      "Autres icônes · Clic droit pour les réglages · ⌥ clic pour tout afficher"
    button.button?.target = self
    button.button?.action = #selector(toggle)
    button.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    curtain = NSStatusBar.system.statusItem(withLength: 1)
    curtain.autosaveName = "Curtain"
    curtain.button?.isEnabled = false
    // Leave the original icons available until permission and the first inventory.
    if ready { fold() }
    let center = NSWorkspace.shared.notificationCenter
    center.addObserver(
      self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
    for event in [
      NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
    ] {
      center.addObserver(self, selector: #selector(queueRefresh), name: event, object: nil)
    }
    NotificationCenter.default.addObserver(
      self, selector: #selector(wake), name: NSApplication.didChangeScreenParametersNotification,
      object: nil)
    makeMenu()
    startUpdates()
    #if PERSONAL
      try? FileManager.default.removeItem(at: home.appendingPathComponent("quit-requested"))
      if CommandLine.arguments.contains("--request-icons") {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
          if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
        }
      }
    #endif
    model.onChange = { [weak self] in
      guard let self else { return }
      if model.access && model.screenAccess && !model.all.isEmpty && !ready {
        defaults.set(true, forKey: "configured")
        fold()
      }
      if pendingPreview {
        pendingPreview = false
        showStrip()
      } else {
        updateStrip()
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.model.refresh() }
    #if PERSONAL
      DispatchQueue.main.asyncAfter(deadline: .now() + 4) { self.openMissingApps() }
    #else
      if !ready { settings() }
    #endif
  }
  var ready: Bool {
    #if PERSONAL
      return true
    #else
      return model.access && model.screenAccess && UserDefaults.standard.bool(forKey: "configured")
    #endif
  }
  func makeMenu() {
    let menu = NSMenu()
    let root = menu.addItem(withTitle: "MenuMinimal", action: nil, keyEquivalent: "")
    let appMenu = NSMenu(title: "MenuMinimal")
    appMenu.addItem(withTitle: "Réglages…", action: #selector(settings), keyEquivalent: ",")
      .target = self
    appMenu.addItem(.separator())
    appMenu.addItem(
      withTitle: "Masquer MenuMinimal", action: #selector(NSApplication.hide(_:)),
      keyEquivalent: "h")
    appMenu.addItem(
      withTitle: "Quitter MenuMinimal", action: #selector(quitRequested), keyEquivalent: "q"
    ).target = self
    root.submenu = appMenu
    let w = menu.addItem(withTitle: "Fenêtre", action: nil, keyEquivalent: "")
    w.submenu = NSMenu(title: "Fenêtre")
    w.submenu?.addItem(
      withTitle: "Fermer", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    NSApp.mainMenu = menu
  }
  @objc func queueRefresh() {
    refreshWork?.cancel()
    let work = DispatchWorkItem { [weak self] in self?.model.refresh() }
    refreshWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: work)
  }
  @objc func wake() {
    sleeping = false
    interaction?.finish()
    closeStrip()
    fold()
    queueRefresh()
  }
  #if PERSONAL
    func openMissingApps() {
      let config = NSWorkspace.OpenConfiguration()
      config.activates = false
      config.addsToRecentItems = false
      for path in [
        "Menu World Time.app", "Setapp/CleanShot X.app", "Setapp/DisplayBuddy.app",
        "Setapp/CleanMyMac.app/Contents/Library/LoginItems/CleanMyMac_5_Setapp_Menu.app",
      ] {
        let url = URL(fileURLWithPath: "/Applications/").appendingPathComponent(path)
        guard let id = Bundle(url: url)?.bundleIdentifier,
          NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
        else { continue }
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in }
      }
    }
  #endif
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    settings()
    return false
  }
  func applicationDidBecomeActive(_ note: Notification) {
    model.access = AXIsProcessTrusted()
    model.screenAccess = CGPreflightScreenCaptureAccess()
    if model.all.isEmpty || !ready { model.refresh() }
  }
  @objc func toggle() {
    if let interaction { interaction.finish() }
    if NSApp.currentEvent?.type == .rightMouseUp
      || NSApp.currentEvent?.modifierFlags.contains(.control) == true
    {
      settings()
      return
    }
    if NSApp.currentEvent?.modifierFlags.contains(.option) == true {
      closeStrip()
      revealOriginals()
      return
    }
    if strip != nil || pendingPreview {
      closeStrip()
      return
    }
    if timeout != nil {
      fold()
      return
    }
    guard model.access, model.screenAccess else {
      settings()
      return
    }
    if model.scanning && model.all.isEmpty {
      pendingPreview = true
      return
    }
    showStrip()
  }
  @objc func fold() {
    timeout?.invalidate()
    timeout = nil
    curtain.length = ready ? 10000 : 1
  }
  func revealOriginals() {
    curtain.length = 1
    timeout?.invalidate()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { [weak self] in
      self?.model.updateImages()
    }
    timeout = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
      guard let self else { return }
      if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }),
        NSEvent.mouseLocation.y > screen.frame.maxY - NSStatusBar.system.thickness
      {
        return
      }
      let items = self.model.extra
      DispatchQueue.global(qos: .utility).async {
        guard !items.contains(where: { statusMenuOpen($0.element) }) else { return }
        DispatchQueue.main.async { if self.timeout != nil { self.fold() } }
      }
    }
  }
  func closeStrip() {
    pendingPreview = false
    if let m = outside {
      NSEvent.removeMonitor(m)
      outside = nil
    }
    if let m = local {
      NSEvent.removeMonitor(m)
      local = nil
    }
    strip?.orderOut(nil)
    strip = nil
    button.button?.highlight(false)
  }
  func showStrip() {
    closeStrip()
    guard let b = button.button, let w = b.window else { return }
    let anchor = w.convertToScreen(b.convert(b.bounds, to: nil))
    guard
      let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? w
        .screen ?? NSScreen.main
    else { return }
    let (width, height) = stripSize(on: screen)
    let mid = anchor.intersects(screen.frame) ? anchor.midX : NSEvent.mouseLocation.x
    let x = max(screen.frame.minX + 12, min(mid - width / 2, screen.frame.maxX - width - 12))
    let y =
      screen.frame.maxY - max(NSStatusBar.system.thickness, screen.safeAreaInsets.top) - height - 6
    let panel = FloatingStrip(
      contentRect: NSRect(x: x.rounded(), y: y.rounded(), width: width, height: height),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.appearance = NSAppearance(named: .darkAqua)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.level = .popUpMenu
    panel.isFloatingPanel = true
    panel.hidesOnDeactivate = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    panel.contentView = StripHost(rootView: stripContent(width: width))
    panel.orderFrontRegardless()
    strip = panel
    b.highlight(true)
    outside = NSEvent.addGlobalMonitorForEvents(matching: [
      .leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown,
    ]) { [weak self] e in
      if e.type != .keyDown || e.keyCode == 53 { self?.closeStrip() }
    }
    local = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown])
    { [weak self] e in
      if e.type == .keyDown {
        if e.keyCode == 53 {
          self?.closeStrip()
          return nil
        }
      } else if e.window !== self?.strip && e.window !== self?.button.button?.window {
        self?.closeStrip()
      }
      return e
    }
  }
  func activate(_ item: Item, pin: Bool) {
    closeStrip()
    if pin {
      model.move(item.id, toTop: true, before: model.top.first?.id)
      settings()
      return
    }
    performMenuAction(item)
  }
  func grant() {
    let options =
      [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    if !AXIsProcessTrustedWithOptions(options),
      let url = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    {
      NSWorkspace.shared.open(url)
    }
  }
  @objc func refreshNow() { model.refresh() }
  @objc func settings() {
    closeStrip()
    model.access = AXIsProcessTrusted()
    if !model.scanning { if model.all.isEmpty { model.refresh() } else { model.updateImages() } }
    if window == nil {
      let host = NSHostingController(
        rootView: SettingsView(
          model: model, grant: { [weak self] in self?.grant() },
          screenGrant: {
            CGRequestScreenCaptureAccess()
            if let url = URL(
              string:
                "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
            {
              NSWorkspace.shared.open(url)
            }
          }, preview: { [weak self] in self?.toggle() }))
      let win = NSWindow(contentViewController: host)
      win.title = "MenuMinimal"
      win.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
      win.isReleasedWhenClosed = false
      win.delegate = self
      let toolbar = NSToolbar(identifier: "MenuMinimalSettings")
      toolbar.delegate = self
      toolbar.displayMode = .iconOnly
      win.toolbar = toolbar
      win.toolbarStyle = .unified
      win.setContentSize(NSSize(width: 706, height: 662))
      win.center()
      win.setFrameAutosaveName("MenuMinimal.Layout")
      window = win
    }
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
  }
  func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    [.flexibleSpace, .init("Refresh")]
  }
  func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    toolbarAllowedItemIdentifiers(toolbar)
  }
  func toolbar(
    _ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
    willBeInsertedIntoToolbar flag: Bool
  ) -> NSToolbarItem? {
    guard id.rawValue == "Refresh" else { return nil }
    let item = NSToolbarItem(itemIdentifier: id)
    item.label = "Actualiser"
    item.toolTip = "Actualiser les icônes"
    item.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: item.label)
    item.target = self
    item.action = #selector(refreshNow)
    return item
  }
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if model.dirty {
      let alert = NSAlert()
      alert.messageText = "Enregistrer la nouvelle disposition ?"
      alert.addButton(withTitle: "Appliquer")
      alert.addButton(withTitle: "Annuler")
      alert.addButton(withTitle: "Ignorer")
      switch alert.runModal() {
      case .alertFirstButtonReturn:
        model.apply()
        if model.dirty { return false }
      case .alertThirdButtonReturn: model.cancel()
      default: return false
      }
    }
    closeStrip()
    return true
  }
}
let app = NSApplication.shared
let delegate = MenuMinimal()
app.setActivationPolicy(.accessory)
app.delegate = delegate
app.run()

// Reuse a single host. Replacing the whole panel on each update would steal
// the hover state, cancel menus and move the window on every timer tick.
final class StripHost: NSHostingView<StripView> {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
extension MenuMinimal {
  func startUpdates() {
    let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
      guard let self, !self.sleeping else { return }
      if self.window?.isVisible == true && (!self.model.access || !self.model.screenAccess) {
        if self.model.access != AXIsProcessTrusted()
          || self.model.screenAccess != CGPreflightScreenCaptureAccess()
        {
          self.model.refresh()
        }
        return
      }
      if self.timeout != nil
        || (self.window?.isVisible == true
          && self.window?.occlusionState.contains(.visible) == true)
      {
        self.model.updateImages()
      }
    }
    timer.tolerance = 0.25
    RunLoop.main.add(timer, forMode: .common)
    for event in [
      NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
      NSWorkspace.screensDidSleepNotification,
    ] {
      NSWorkspace.shared.notificationCenter.addObserver(
        self, selector: #selector(suspend), name: event, object: nil)
    }
    for event in [
      NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.screensDidWakeNotification,
    ] {
      NSWorkspace.shared.notificationCenter.addObserver(
        self, selector: #selector(wake), name: event, object: nil)
    }
    model.onPixels = { [weak self] in self?.updateStrip() }
  }
  @objc func suspend() {
    interaction?.finish()
    sleeping = true
    closeStrip()
    fold()
  }
  func updateStrip() {
    guard let panel = strip, let host = panel.contentView as? StripHost, let screen = panel.screen
    else { return }
    let (width, height) = stripSize(on: screen)
    var frame = panel.frame
    let minX = screen.frame.minX + 12
    let maxX = screen.frame.maxX - width - 12
    frame.origin.x = max(minX, min(maxX, frame.midX - width / 2)).rounded()
    frame.origin.y = frame.maxY - height
    frame.size = NSSize(width: width, height: height)
    let view = stripContent(width: width)
    host.rootView = view
    if !panel.frame.equalTo(frame) { panel.setFrame(frame, display: true) }
  }
  func stripContent(width: CGFloat) -> StripView {
    StripView(
      items: model.extra, size: CGFloat(model.size),
      choose: { [weak self] item, pin in self?.activate(item, pin: pin) },
      settings: { [weak self] in self?.settings() }, width: width)
  }
  func stripSize(on screen: NSScreen) -> (CGFloat, CGFloat) {
    let size = CGFloat(model.size)
    let total = model.extra.reduce(CGFloat.zero) { n, item in
      n
        + min(
          item.domain == clockID ? 148 : 82,
          item.icon.map { $0.size.width * size * 39 / 23 / $0.size.height } ?? 64)
    }
    return (min(screen.frame.width - 24, model.extra.isEmpty ? 240 : ceil(total) + 66), size + 28)
  }
  @objc func quitRequested() {
    guard window?.isVisible != true || windowShouldClose(window!) else { return }
    #if PERSONAL
      FileManager.default.createFile(
        atPath: home.appendingPathComponent("quit-requested").path, contents: nil)
    #endif
    NSApp.terminate(nil)
  }
  func performMenuAction(_ item: Item) {
    interaction?.finish()
    let session = MenuInteraction(owner: self, item: item)
    interaction = session
    session.begin()
  }
}
func statusMenuOpen(_ el: AXUIElement) -> Bool {
  guard let children = axValue(el, kAXChildrenAttribute) as? [AXUIElement] else { return false }
  return children.contains {
    axValue($0, kAXRoleAttribute) as? String == "AXMenu"
      && (axValue($0, "AXVisible") as? Bool) == true
  }
}
func pressExtra(_ item: Item) -> Bool {
  guard AXIsProcessTrusted(),
    let process = NSRunningApplication.runningApplications(withBundleIdentifier: item.domain).first
  else { return false }
  let button = item.element
  var pid: pid_t = 0
  guard AXUIElementGetPid(button, &pid) == .success, pid == process.processIdentifier else {
    return false
  }
  // WindowServer can finish its update before the AX frame changes. Never
  // post a second press to a button whose first action may have succeeded.
  var ready = false
  for attempt in 0..<18 {
    guard
      let current = StatusWindow.list().first(where: {
        $0.id == item.window && $0.title == item.key
      })
    else { return false }
    var point = CGPoint.zero
    if let ref = axValue(button, kAXPositionAttribute), CFGetTypeID(ref) == AXValueGetTypeID(),
      AXValueGetValue(ref as! AXValue, .cgPoint, &point),
      abs(point.x - current.rect.minX) <= 10 && abs(point.y - current.rect.minY) < 20
    {
      ready = true
      break
    }
    if attempt < 17 { usleep(16000) }
  }
  guard ready else { return false }
  AXUIElementSetMessagingTimeout(button, 0.65)
  let status = AXUIElementPerformAction(button, kAXPressAction as CFString)
  if status == .success { return true }
  guard status == .cannotComplete else { return false }
  if statusMenuOpen(button) { return true }
  let onscreen = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]] ?? []
  return onscreen.contains {
    ($0["kCGWindowOwnerPID"] as? Int32) == process.processIdentifier
      && ($0["kCGWindowLayer"] as? Int) != 25
  }
}
