import AppKit
import ApplicationServices

struct StatusWindow {
  let id: CGWindowID
  let rect: CGRect
  let title: String
  let rendered: Bool
  static func list() -> [StatusWindow] {
    guard
      let pid = NSRunningApplication.runningApplications(withBundleIdentifier: ccID).first?
        .processIdentifier,
      let rows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], 0)
        as? [[String: Any]]
    else { return [] }
    return rows.compactMap { row -> StatusWindow? in
      guard (row["kCGWindowOwnerPID"] as? Int32) == pid, (row["kCGWindowLayer"] as? Int) == 25,
        let id = row["kCGWindowNumber"] as? UInt32,
        let b = row["kCGWindowBounds"] as? [String: Double],
        let x = b["X"], let y = b["Y"], let w = b["Width"], let h = b["Height"],
        w > 10, h >= 20, h < 65
      else { return nil }
      return StatusWindow(
        id: id, rect: CGRect(x: x, y: y, width: w, height: h),
        title: row["kCGWindowName"] as? String ?? "",
        rendered: (row["kCGWindowIsOnscreen"] as? Bool) == true)
    }.sorted { $0.rect.minX < $1.rect.minX }
  }
}

struct Source {
  let domain: String
  let name: String
  let x: CGFloat
  let y: CGFloat
  let element: AXUIElement
}
// Only inspect AXExtrasMenuBar. Ordinary windows, menu commands and text are never read.
func extraSources(only: String? = nil) -> [Source] {
  guard AXIsProcessTrusted() else { return [] }
  var found = [Source]()
  for app in NSWorkspace.shared.runningApplications {
    guard let id = app.bundleIdentifier, only == nil || only == id, id != "dev.melvynx.MenuMinimal",
      !id.contains("/"), app.activationPolicy != .prohibited || id == ccID
    else { continue }
    let element = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(element, 0.12)
    guard let bar = axValue(element, kAXExtrasMenuBarAttribute),
      CFGetTypeID(bar) == AXUIElementGetTypeID(),
      let children = axValue(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement]
    else { continue }
    for c in children {
      var point = CGPoint.zero
      guard let p = axValue(c, kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
        AXValueGetValue(p as! AXValue, .cgPoint, &point)
      else { continue }
      found.append(
        Source(
          domain: id, name: helperNames[id] ?? app.localizedName ?? id, x: point.x, y: point.y,
          element: c))
    }
  }
  return found
}
enum StatusImages {
  // Capture only the transparent, individual menu item window, never the display.
  typealias Snapshot = @convention(c) (CGRect, UInt32, CGWindowID, UInt32) -> Unmanaged<CGImage>?
  static let snapshot: Snapshot? = dlsym(
    UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"
  ).map { unsafeBitCast($0, to: Snapshot.self) }
  // Check visible alpha and retain colour (flags, Siri, notifications).
  // For monochrome symbols AppKit can supply the current foreground colour.
  static func visual(_ cg: CGImage, size: CGSize) -> NSImage? {
    let length = cg.width * cg.height * 4
    guard
      let context = CGContext(
        data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8,
        bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
    guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
    var count = 0
    var colour = 0
    var light = 0
    var dark = 0
    for i in stride(from: 0, to: length, by: 4) where pixels[i + 3] > 100 {
      count += 1
      let r = Int(pixels[i])
      let g = Int(pixels[i + 1])
      let b = Int(pixels[i + 2])
      if max(r, g, b) - min(r, g, b) > 20 { colour += 1 }
      if r > Int(pixels[i + 3]) * 3 / 4 { light += 1 }
      if r < Int(pixels[i + 3]) / 4 { dark += 1 }
    }
    guard count > 8 else { return nil }
    let image = NSImage(cgImage: cg, size: size)
    image.isTemplate = colour < 4 && min(dark, light) < 8
    return image
  }
  static func image(_ window: StatusWindow, id: String, cacheOnly: Bool = false) -> NSImage? {
    guard !id.contains("/"), id.utf8.count < 235, window.rect.width < 600 else { return nil }
    let path = home.appendingPathComponent("Icons").appendingPathComponent(id + ".png")
    if !cacheOnly, window.rendered, CGPreflightScreenCaptureAccess(), let snapshot,
      let img = snapshot(
        window.rect, CGWindowListOption.optionIncludingWindow.rawValue, window.id,
        CGWindowImageOption.boundsIgnoreFraming.rawValue
          | CGWindowImageOption.bestResolution.rawValue)?.takeRetainedValue(),
      img.width > 2, img.height > 2, let image = visual(img, size: window.rect.size)
    {
      let rep = NSBitmapImageRep(cgImage: img)
      if let data = rep.representation(using: .png, properties: [:]),
        data != (try? Data(contentsOf: path))
      {
        try? data.write(to: path, options: .atomic)
      }
      return image
    }
    guard let data = try? Data(contentsOf: path), let rep = NSBitmapImageRep(data: data),
      let image = rep.cgImage
    else { return nil }
    return visual(
      image,
      size: NSSize(
        width: CGFloat(image.width) * window.rect.height / CGFloat(image.height),
        height: window.rect.height))
  }
}
func statusInventory(only: String? = nil) -> ([Item], [Item])? {
  var sources = extraSources(only: only)
  let windows = StatusWindow.list()
  guard let divider = windows.first(where: { $0.title == "Curtain" }),
    let more = windows.first(where: {
      $0.title == "More" && abs($0.rect.minY - divider.rect.minY) < 1
    })
  else { return nil }
  var main = [Item]()
  var lower = [Item]()
  var ids = Set<String>()
  for w in windows where abs(w.rect.minY - divider.rect.minY) < 1 && w.rect.width < 600 {
    if ["Clock", "More", "Curtain", "BentoBox-0", "BentoBox"].contains(w.title) { continue }
    let visible = w.rect.minX >= more.rect.maxX - 1
    guard visible || w.rect.maxX <= divider.rect.minX + 1 else { continue }
    let candidates = sources.filter {
      abs($0.x - w.rect.minX) <= 10 && abs($0.y - w.rect.minY) < 20
    }
    guard let source = candidates.min(by: { abs($0.x - w.rect.minX) < abs($1.x - w.rect.minX) })
    else { continue }
    sources.removeAll { CFEqual($0.element, source.element) }
    let key = w.title.isEmpty ? "Item-0" : w.title
    var identifier = source.domain + "|" + key
    var ordinal = 1
    while !ids.insert(identifier).inserted {
      ordinal += 1
      identifier = source.domain + "|" + key + "#" + String(ordinal)
    }
    let p = positions(source.domain)[key] ?? (visible ? 110 : 1500)
    let icon = StatusImages.image(w, id: identifier, cacheOnly: !w.rendered)
    let item = Item(
      domain: source.domain, name: source.name, key: key, position: p, icon: icon, window: w.id,
      element: source.element, ordinal: ordinal)
    if visible { main.append(item) } else { lower.append(item) }
  }
  return main.isEmpty && lower.isEmpty ? nil : (main, lower)
}
func previewControls(_ windows: [StatusWindow]) -> [NSImage] {
  guard let bar = windows.first(where: { $0.title == "More" }) else { return [] }
  return windows.filter {
    ["BentoBox-0", "Clock"].contains($0.title) && $0.rect.minY == bar.rect.minY
  }.compactMap { StatusImages.image($0, id: "system-" + $0.title) }
}
