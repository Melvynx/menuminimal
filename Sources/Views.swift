import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct Glyph: View {
  let item: Item
  let size: CGFloat
  // The strip keeps its historical caps: main.swift sizes the panel with the same formula.
  var limit: CGFloat? = nil
  static func width(_ item: Item, size: CGFloat, limit: CGFloat? = nil) -> CGFloat {
    min(
      limit ?? (item.domain == clockID ? 148 : 82),
      item.icon.map { $0.size.width * size / $0.size.height } ?? 64)
  }
  var body: some View {
    Group {
      if let icon = item.icon {
        Image(nsImage: icon).resizable().interpolation(.high).scaledToFit()
      } else {
        Text(item.name).font(.caption).lineLimit(1)
      }
    }.frame(width: Self.width(item, size: size, limit: limit), height: size).accessibilityHidden(
      true)
  }
}

// Captured icons keep the ink of the real menu bar (often white, even in light mode).
// The trays follow that ink so the icons always stay legible.
enum Ink {
  private static let cache = NSCache<NSImage, NSNumber>()
  static func scheme(_ items: [Item], fallback: ColorScheme) -> ColorScheme {
    let values = items.compactMap { $0.icon.flatMap(luminance) }
    guard !values.isEmpty else { return fallback }
    return values.filter { $0 > 0.5 }.count * 2 >= values.count ? .dark : .light
  }
  private static func luminance(_ image: NSImage) -> Double? {
    if let known = cache.object(forKey: image) {
      return known.doubleValue < 0 ? nil : known.doubleValue
    }
    var value = -1.0
    let side = 24
    var pixels = [UInt8](repeating: 0, count: side * side * 4)
    if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
      pixels.withUnsafeMutableBytes { buffer in
        CGContext(
          data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
          bytesPerRow: side * 4,
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
          .draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
      }
      var light = 0.0
      var alpha = 0.0
      for i in stride(from: 0, to: pixels.count, by: 4) {
        light +=
          0.2126 * Double(pixels[i]) + 0.7152 * Double(pixels[i + 1]) + 0.0722
          * Double(pixels[i + 2])
        alpha += Double(pixels[i + 3])
      }
      if alpha > 0 { value = light / alpha }
    }
    cache.setObject(NSNumber(value: value), forKey: image)
    return value < 0 ? nil : value
  }
}

struct Flow: Layout {
  static let gap: CGFloat = 2
  static func frames(_ sizes: [CGSize], width: CGFloat) -> [CGRect] {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var line: CGFloat = 0
    return sizes.map { size in
      if x > 0 && x + size.width > width + 0.5 {
        x = 0
        y += line + gap
        line = 0
      }
      defer {
        x += size.width + gap
        line = max(line, size.height)
      }
      return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
  }
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let frames = Self.frames(
      subviews.map { $0.sizeThatFits(.unspecified) }, width: proposal.width ?? .infinity)
    return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
  }
  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    let frames = Self.frames(subviews.map { $0.sizeThatFits(.unspecified) }, width: bounds.width)
    for (view, frame) in zip(subviews, frames) {
      view.place(
        at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
        proposal: ProposedViewSize(frame.size))
    }
  }
}

// Where the dragged icon would land: a row, and an index among the other icons of that row.
struct Landing: Equatable {
  let top: Bool
  let index: Int
}
final class DragSession: ObservableObject {
  @Published var landing: Landing?
  @Published var location: CGPoint?
  var bounds = [Bool: CGRect]()
  var cancelled = false
  static var motion: Animation? {
    NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
      ? nil : .snappy(duration: 0.26, extraBounce: 0.04)
  }
  func land(_ value: Landing?) {
    guard landing != value else { return }
    withAnimation(Self.motion) { landing = value }
  }
  func track(_ item: Item, _ model: Model, _ point: CGPoint) {
    guard !cancelled, !model.scanning else { return }
    model.dragged = item.id
    location = point
    guard
      let (top, frame) = bounds.first(where: { $0.value.insetBy(dx: -6, dy: -6).contains(point) })
    else {
      land(nil)
      return
    }
    let destination = Destination(model: model, top: top, width: frame.width)
    if let index = destination.slot(CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)) {
      land(Landing(top: top, index: index))
    }
  }
  func end(_ model: Model, commit: Bool) {
    if commit, let id = model.dragged, let target = landing, !cancelled {
      let row = (target.top ? model.top : model.extra).filter { $0.id != id }
      withAnimation(Self.motion) {
        model.move(
          id, toTop: target.top,
          before: row.indices.contains(target.index) ? row[target.index].id : nil)
        landing = nil
      }
    }
    model.dragged = nil
    location = nil
    land(nil)
    cancelled = false
  }
}
struct Destination {
  let model: Model
  let top: Bool
  let width: CGFloat
  private var others: [Item] { (top ? model.top : model.extra).filter { $0.id != model.dragged } }
  // Try every slot and keep the one that opens closest to the pointer. The result depends only
  // on the pointer, never on tiles in motion, so the row cannot flicker between two positions.
  func slot(_ point: CGPoint) -> Int? {
    guard let item = model.all.first(where: { $0.id == model.dragged }) else { return nil }
    let sizes = others.map(Tile.size)
    let x = point.x - Tray.inset
    let y = point.y - Tray.inset
    func distance(_ index: Int) -> CGFloat {
      var row = sizes
      row.insert(Tile.size(item), at: index)
      let frame = Flow.frames(row, width: width - 2 * Tray.inset)[index]
      return abs(frame.midX - x) + abs(frame.midY - y) * 8
    }
    return (0...sizes.count).map { ($0, distance($0)) }.min { $0.1 < $1.1 }?.0
  }
}
struct Tile: View {
  @ObservedObject var model: Model
  let session: DragSession
  let item: Item
  let top: Bool
  let ghost: Bool
  let plate: Color
  let scheme: ColorScheme
  @State private var hovered = false
  static let iconLimit: CGFloat = 300
  static func size(_ item: Item) -> CGSize {
    CGSize(width: max(76, Glyph.width(item, size: 39, limit: iconLimit) + 16), height: 66)
  }
  private var destination: String { top ? "Masquer sous « … »" : "Afficher dans la barre" }
  private func move(_ change: () -> Void) {
    hovered = false
    withAnimation(DragSession.motion, change)
  }
  private func transfer() { move { model.move(item.id, toTop: !top) } }
  private func step(right: Bool) { move { model.step(item, right: right) } }
  var body: some View {
    let row = top ? model.top : model.extra
    let size = Self.size(item)
    let active = hovered && !ghost && session.landing == nil
    VStack(spacing: 1) {
      Glyph(item: item, size: 39, limit: Self.iconLimit)
      Text(item.name).font(.caption).foregroundStyle(active ? .primary : .secondary)
        .lineLimit(1).minimumScaleFactor(0.85).padding(.horizontal, 4)
    }
    .frame(width: size.width, height: size.height)
    .opacity(ghost ? 0.3 : 1)
    .background(.primary.opacity(active ? 0.09 : 0), in: .rect(cornerRadius: 11))
    .overlay {
      if ghost && session.landing?.top == top {
        RoundedRectangle(cornerRadius: 11).fill(Color.accentColor.opacity(0.14))
          .strokeBorder(
            Color.accentColor.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
      }
    }
    .contentShape(.rect)
    .pointerStyle(.grabIdle)
    .gesture(
      DragGesture(minimumDistance: 3, coordinateSpace: .named("editor"))
        .onChanged { value in
          hovered = false
          session.track(item, model, value.location)
        }
        .onEnded { value in
          session.track(item, model, value.location)
          session.end(model, commit: true)
        }
    )
    .overlay(alignment: .topTrailing) {
      if active {
        Button(action: transfer) {
          Image(systemName: top ? "arrow.down.circle.fill" : "arrow.up.circle.fill")
            .symbolRenderingMode(.palette).foregroundStyle(.white, Color.accentColor)
            .font(.system(size: 16)).frame(width: 24, height: 24).contentShape(.rect)
        }
        .buttonStyle(.plain).pointerStyle(.default).help(destination)
        .transition(.opacity)
      }
    }
    .onHover { value in withAnimation(.easeOut(duration: 0.12)) { hovered = value } }
    .help(item.name)
    .contextMenu {
      Button(destination, systemImage: top ? "arrow.down" : "arrow.up", action: transfer)
      Divider()
      Button("Vers la gauche", systemImage: "arrow.left") { step(right: false) }.disabled(
        row.first?.id == item.id)
      Button("Vers la droite", systemImage: "arrow.right") { step(right: true) }.disabled(
        row.last?.id == item.id)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(item.name)
    .accessibilityAction(named: Text(destination), transfer)
    .accessibilityAction(named: Text("Vers la gauche")) { step(right: false) }
    .accessibilityAction(named: Text("Vers la droite")) { step(right: true) }
  }
}
struct Tray: View {
  static let inset: CGFloat = 8
  @ObservedObject var model: Model
  @ObservedObject var session: DragSession
  let top: Bool
  @Environment(\.colorScheme) private var system
  private var targeted: Bool { session.landing?.top == top }
  // While hovering, the neighbours make room and the dragged icon appears in its future slot.
  private var shown: [Item] {
    let list = top ? model.top : model.extra
    guard let landing = session.landing, landing.top == top,
      let item = model.all.first(where: { $0.id == model.dragged })
    else { return list }
    var result = list.filter { $0.id != item.id }
    result.insert(item, at: min(landing.index, result.count))
    return result
  }
  private func plate(_ scheme: ColorScheme) -> Color {
    scheme == .dark
      ? Color(white: system == .dark ? 0.2 : 0.17) : Color(white: system == .dark ? 0.9 : 0.97)
  }
  var body: some View {
    let list = shown
    let scheme = Ink.scheme(model.all, fallback: system)
    VStack(alignment: .leading, spacing: 7) {
      HStack(alignment: .firstTextBaseline) {
        Text(top ? "Barre des menus" : "Deuxième ligne").font(.headline)
          .accessibilityAddTraits(.isHeader)
        Spacer()
        Text(top ? "Toujours visibles" : "Clic sur « … »").font(.callout).foregroundStyle(
          .secondary)
      }.padding(.horizontal, 4)
      Flow {
        ForEach(list) { item in
          Tile(
            model: model, session: session, item: item, top: top,
            ghost: session.landing != nil && item.id == model.dragged, plate: plate(scheme),
            scheme: scheme
          )
          .transition(.scale(scale: 0.85).combined(with: .opacity))
        }
      }
      .frame(maxWidth: .infinity, minHeight: 66, alignment: .topLeading)
      .overlay {
        if list.isEmpty {
          if model.scanning {
            ProgressView().controlSize(.small).accessibilityLabel("Lecture des icônes")
          } else {
            Label("Dépose une icône ici", systemImage: "arrow.down.to.line.compact")
              .foregroundStyle(.secondary)
          }
        }
      }
      .padding(Self.inset)
      .background(plate(scheme), in: .rect(cornerRadius: 19))
      .overlay {
        RoundedRectangle(cornerRadius: 19)
          .strokeBorder(
            targeted ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: targeted ? 2 : 1
          )
          .allowsHitTesting(false)
      }
      .environment(\.colorScheme, scheme)
      .contentShape(.rect)
      .onGeometryChange(for: CGRect.self) {
        $0.frame(in: .named("editor"))
      } action: {
        session.bounds[top] = $0
      }
    }
  }
}
struct SettingRow<Control: View>: View {
  let title: String
  let detail: String
  let symbol: String
  @ViewBuilder let control: () -> Control
  var body: some View {
    HStack(spacing: 11) {
      Image(systemName: symbol).font(.system(size: 16)).foregroundStyle(.secondary).frame(width: 24)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 1) {
        Text(title)
        if !detail.isEmpty {
          Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(
            horizontal: false, vertical: true)
        }
      }
      Spacer(minLength: 12)
      control()
    }.padding(.horizontal, 14).padding(.vertical, 10)
  }
}
struct SettingsView: View {
  @ObservedObject var model: Model
  let grant: () -> Void
  let screenGrant: () -> Void
  let preview: () -> Void
  @StateObject private var session = DragSession()
  var body: some View {
    VStack(spacing: 0) {
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          if model.access && model.screenAccess {
            LayoutPreview(model: model, session: session, preview: preview)
          }
          Tray(model: model, session: session, top: true).disabled(model.scanning)
          Tray(model: model, session: session, top: false).disabled(model.scanning)
          VStack(spacing: 0) {
            SettingRow(
              title: "Taille des icônes de la deuxième ligne", detail: "", symbol: "textformat.size"
            ) {
              Picker("Taille des icônes", selection: $model.size) {
                Text("Petite").tag(19)
                Text("Normale").tag(23)
                Text("Grande").tag(29)
              }.pickerStyle(.segmented).labelsHidden().frame(width: 220)
            }
            if !model.screenAccess {
              Divider().padding(.leading, 49)
              SettingRow(
                title: "Icônes de la barre des menus",
                detail: "Autorise l’enregistrement de l’écran pour afficher les vraies icônes.",
                symbol: "menubar.rectangle"
              ) {
                Button("Autoriser…", action: screenGrant)
              }
            }
            if !model.access {
              Divider().padding(.leading, 49)
              SettingRow(
                title: "Accès aux menus",
                detail: model.access
                  ? "Un clic ouvre le menu de l’app quand elle le permet."
                  : "Autorise l’accessibilité pour ouvrir les menus depuis la deuxième ligne.",
                symbol: "accessibility"
              ) {
                if model.access {
                  Label {
                    Text("Activé").foregroundStyle(.secondary)
                  } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                  }
                } else {
                  Button("Autoriser…", action: grant)
                }
              }
            }
          }
          .background(.primary.opacity(0.04), in: .rect(cornerRadius: 16))
          .overlay {
            RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.08))
              .allowsHitTesting(false)
          }
          if !model.error.isEmpty {
            Label(model.error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
              .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
          }
        }.padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 18)
      }
      Divider()
      VStack(alignment: .leading, spacing: 10) {
        Label(
          model.dirty
            ? "La barre des menus se recharge brièvement quand tu appliques le nouvel ordre."
            : "Fais glisser les icônes pour les déplacer ou changer de ligne.",
          systemImage: model.dirty ? "info.circle" : "hand.draw"
        )
        .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 4)
        HStack(spacing: 8) {
          Button("Par défaut") { withAnimation(DragSession.motion) { model.reset() } }
            .disabled(model.scanning).help("Revenir à la disposition d’origine")
          Button("Aperçu", systemImage: "ellipsis.circle", action: preview)
            .disabled(model.scanning).help("Afficher la deuxième ligne")
          Spacer()
          if model.scanning {
            ProgressView().controlSize(.small).accessibilityLabel("Actualisation")
          }
          if model.dirty {
            Button("Annuler") { withAnimation(DragSession.motion) { model.cancel() } }
          }
          Button("Appliquer") { model.apply() }.buttonStyle(.borderedProminent)
            .disabled(!model.dirty || model.scanning).keyboardShortcut(.defaultAction)
        }.controlSize(.large)
      }.padding(.horizontal, 20).padding(.vertical, 13)
    }.frame(minWidth: 625, minHeight: 460)
      .coordinateSpace(name: "editor")
      .overlay(alignment: .topLeading) {
        if let point = session.location,
          let item = model.all.first(where: { $0.id == model.dragged })
        {
          Glyph(item: item, size: 39, limit: 300).padding(.horizontal, 10).padding(.vertical, 2)
            .background(Color(white: 0.16), in: .capsule)
            .overlay { Capsule().strokeBorder(.white.opacity(0.18)) }
            .shadow(color: .black.opacity(0.25), radius: 9, y: 5)
            .environment(\.colorScheme, .dark)
            .position(point)
            .allowsHitTesting(false)
        }
      }
      .onExitCommand {
        if model.dragged != nil {
          session.end(model, commit: false)
          session.cancelled = true
        } else if model.dirty {
          model.cancel()
        } else {
          NSApp.keyWindow?.performClose(nil)
        }
      }
      .onDisappear { session.end(model, commit: false) }
  }
}
struct BarButton<Content: View>: View {
  let name: String
  let action: () -> Void
  @ViewBuilder let content: () -> Content
  @State private var hover = false
  var body: some View {
    Button(action: action) { content().contentShape(.rect) }
      .buttonStyle(.plain)
      .background(.primary.opacity(hover ? 0.11 : 0), in: .circle)
      .onHover { hover = $0 }
      .help(name).accessibilityLabel(name)
  }
}
struct StripView: View {
  let items: [Item]
  let size: CGFloat
  let choose: (Item, Bool) -> Void
  let settings: () -> Void
  let width: CGFloat
  var body: some View {
    HStack(spacing: 5) {
      if items.isEmpty {
        Text("Aucune icône masquée").foregroundStyle(.secondary).padding(.horizontal, 8)
      } else {
        ScrollView(.horizontal) {
          HStack(spacing: 0) {
            ForEach(items) { item in
              BarButton(name: item.name, action: { choose(item, false) }) {
                Glyph(item: item, size: size * 39 / 23)
              }
              .contextMenu {
                Button("Épingler dans la barre", systemImage: "pin") { choose(item, true) }
                Button("Ouvrir", systemImage: "arrow.up.forward.app") { choose(item, false) }
              }
            }
          }
        }.scrollIndicators(.hidden).frame(width: width - 66)
      }
      Divider().frame(height: size - 1).padding(.horizontal, 3)
      BarButton(name: "Réglages de MenuMinimal", action: settings) {
        Image(systemName: "gearshape").font(.system(size: 16, weight: .medium)).frame(
          width: 30, height: size + 8)
      }
    }.padding(.horizontal, 10).frame(width: width, height: size + 28)
      .glassEffect(.regular, in: .capsule)
  }
}

// A small, live view of the layout, with the same status images as the two
// editable rows. The artwork comes from the user's macOS installation.
struct LayoutPreview: View {
  @ObservedObject var model: Model
  @ObservedObject var session: DragSession
  let preview: () -> Void
  static let art = NSImage(
    contentsOfFile: "/System/Library/Desktop Pictures/.thumbnails/Monterey Graphic Dark.heic")
  private func items(_ top: Bool) -> [Item] {
    let row = top ? model.top : model.extra
    guard let landing = session.landing,
      let item = model.all.first(where: { $0.id == model.dragged })
    else { return row }
    var next = row.filter { $0.id != item.id }
    if landing.top == top { next.insert(item, at: min(next.count, landing.index)) }
    return next
  }
  private func primary(_ pinned: [Item], zoom: CGFloat, scheme: ColorScheme) -> some View {
    HStack(spacing: 0) {
      Spacer(minLength: 0)
      Image(systemName: "ellipsis").font(.system(size: 16 * zoom, weight: .bold)).frame(
        width: 36 * zoom)
      ForEach(pinned) { item in
        Glyph(item: item, size: 39 * zoom, limit: 300)
      }
      ForEach(Array(model.fixedControls.enumerated()), id: \.offset) { _, image in
        Image(nsImage: image).resizable().scaledToFit().frame(
          width: image.size.width * zoom, height: 39 * zoom)
      }
    }
    .padding(.horizontal, 12).frame(height: 40)
    .background((scheme == .dark ? Color.black : Color.white).opacity(0.28))
    .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.16)).frame(height: 0.5) }
  }
  private func secondary(_ hidden: [Item], proposed: CGFloat, ratio: CGFloat) -> some View {
    HStack(spacing: 0) {
      ForEach(hidden) { item in
        Glyph(item: item, size: proposed * ratio, limit: 300)
      }
      if !hidden.isEmpty { Divider().frame(height: 18).padding(.horizontal, 5) }
      Image(systemName: "gearshape").font(.system(size: 15 * ratio, weight: .medium)).frame(
        width: 24)
    }
    .padding(.horizontal, 10).frame(height: 52)
    .glassEffect(.regular, in: .capsule)
    .shadow(color: .black.opacity(0.22), radius: 8, y: 4)
    .frame(maxWidth: .infinity, alignment: .center)
  }
  private var preferredWidth: CGFloat {
    var w: CGFloat = 36
    for item in items(true) { w += Glyph.width(item, size: 39, limit: 300) }
    for img in model.fixedControls { w += img.size.width }
    return w
  }
  var body: some View {
    let pinned = items(true)
    let hidden = items(false)
    let scheme = Ink.scheme(model.all, fallback: .dark)
    GeometryReader { geo in
      let available = geo.size.width - 24
      let upperWidth = preferredWidth
      let zoom = min(1, available / upperWidth)
      let proposed = CGFloat(model.size) * 39 / 23
      let lowerWidth = hidden.reduce(CGFloat(55)) {
        $0 + Glyph.width($1, size: proposed, limit: 300)
      }
      let ratio = min(1, available / lowerWidth)
      ZStack(alignment: .topTrailing) {
        LinearGradient(
          colors: [.indigo, .blue], startPoint: .topLeading, endPoint: .bottomTrailing)
        if let art = Self.art {
          Image(nsImage: art).resizable().scaledToFill().frame(
            width: geo.size.width, height: geo.size.height
          )
          .clipped().allowsHitTesting(false)
        }
        VStack(alignment: .trailing, spacing: 10) {
          primary(pinned, zoom: zoom, scheme: scheme)
          secondary(hidden, proposed: proposed, ratio: ratio)
        }
        .foregroundStyle(.primary)
        .environment(\.colorScheme, scheme)
      }
      .clipShape(.rect(cornerRadius: 19))
      .overlay {
        RoundedRectangle(cornerRadius: 19).strokeBorder(.white.opacity(0.17), lineWidth: 1)
      }
      .contentShape(.rect(cornerRadius: 19))
      .onTapGesture(perform: preview)
      .help("Afficher la deuxième ligne sous la barre des menus")
      .accessibilityElement(children: .ignore).accessibilityLabel("Aperçu de la barre des menus")
      .accessibilityAddTraits(.isButton).accessibilityAction { preview() }
    }.frame(height: 114)
  }
}
