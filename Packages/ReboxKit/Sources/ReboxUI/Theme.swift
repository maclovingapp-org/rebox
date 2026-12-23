import AppKit
import CoreText
import SwiftUI

enum Metrics {
    static let sidebarWidth: CGFloat = 248
    static let headerHeight: CGFloat = 60
    static let controlHeight: CGFloat = 30
    static let trafficLightsInset: CGFloat = 46
    static let rowHeight: CGFloat = 30
    static let iconColumn: CGFloat = 18
    static let avatar: CGFloat = 34
    /// The outer margin of every pane.
    static let gutter: CGFloat = 16
    /// Everything is square-cornered; this only takes the edge off.
    static let radius: CGFloat = 2
    static let listWidths: ClosedRange<Double> = 320...560
    static let detailMinimum: CGFloat = 420
}

/// Colour roles. Views never use literal colours.
public enum Palette {
    /// Behind everything.
    public static let ground = dynamic(light: 0xF4F4F4, dark: 0x151515)
    /// Buttons and fields on the ground.
    public static let surface = dynamic(light: 0xFFFFFF, dark: 0x222222)
    /// Selected rows, chips and avatars.
    public static let fill = dynamic(light: 0xE9E9E9, dark: 0x2A2A2A)
    public static let hover = dynamic(light: 0xEEEEEE, dark: 0x1F1F1F)
    public static let hairline = dynamic(light: 0xE2E2E2, dark: 0x2E2E2E, lightContrast: 0x8A8A8A, darkContrast: 0x8A8A8A)
    public static let ink = dynamic(light: 0x171717, dark: 0xEDEDED)
    public static let inkHover = dynamic(light: 0x3A3A3A, dark: 0xCFCFCF)
    public static let secondary = dynamic(light: 0x595959, dark: 0xA6A6A6, lightContrast: 0x3A3A3A, darkContrast: 0xD0D0D0)
    public static let tertiary = dynamic(light: 0x707070, dark: 0x8C8C8C, lightContrast: 0x4A4A4A, darkContrast: 0xC0C0C0)
    /// Orange for marks and fills.
    public static let accent = dynamic(light: 0xF2560D, dark: 0xFF6A1F)
    /// Orange for text, darker so it stays readable.
    public static let accentText = dynamic(light: 0xD44A00, dark: 0xFF7D3A, lightContrast: 0xA83A00, darkContrast: 0xFFA377)
    public static let accentFill = dynamic(light: 0xFCE2D5, dark: 0x3D2215)
    static let good = dynamic(light: 0x2E8B57, dark: 0x4CC38A)
    static let caution = dynamic(light: 0xB7791F, dark: 0xF1A10D)
    static let bad = dynamic(light: 0xC62A2F, dark: 0xFF6369)
    /// Email designs assume a white page, in dark mode too.
    static let paper = Color.white

    /// A label's colour, from Resend's "#RRGGBB".
    static func label(_ hex: String) -> Color {
        guard hex.hasPrefix("#"), let value = UInt32(hex.dropFirst(), radix: 16) else { return tertiary }
        return Color(nsColor: rgb(value))
    }

    /// Each inbox gets its own colour, in order.
    static func inbox(_ index: Int) -> Color {
        let colors: [UInt32] = [0x2F6FE4, 0xFF8A1F, 0x2E9E6B, 0x8E5BD9, 0xD9487D, 0x1C9DB0]
        return Color(nsColor: rgb(colors[index % colors.count]))
    }

    private static func rgb(_ value: UInt32) -> NSColor {
        NSColor(srgbRed: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255, alpha: 1)
    }

    /// Follows light and dark mode, and Increase Contrast where it makes a difference.
    private static func dynamic(light: UInt32, dark: UInt32, lightContrast: UInt32? = nil, darkContrast: UInt32? = nil) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            switch appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
            case .darkAqua?: rgb(dark)
            case .accessibilityHighContrastAqua?: rgb(lightContrast ?? light)
            case .accessibilityHighContrastDarkAqua?: rgb(darkContrast ?? dark)
            default: rgb(light)
            }
        })
    }
}

/// Geist Mono, bundled with the app. Falls back to the system's monospaced font.
public enum Typeface {
    public enum Weight: String, CaseIterable { case regular = "Regular", medium = "Medium", semibold = "SemiBold" }

    private static let isAvailable: Bool = {
        for weight in Weight.allCases {
            guard let url = Bundle.module.url(forResource: "GeistMono-\(weight.rawValue)", withExtension: "ttf", subdirectory: "Fonts") else { return false }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        return NSFont(name: "GeistMono-Regular", size: 13) != nil
    }()

    public static func font(_ size: CGFloat, _ weight: Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        if isAvailable { return .custom("GeistMono-\(weight.rawValue)", size: size, relativeTo: style) }
        let system: Font.Weight = switch weight { case .regular: .regular; case .medium: .medium; case .semibold: .semibold }
        return .system(size: size, weight: system, design: .monospaced)
    }
}

/// Two typefaces, one rule: the system font for anything read as text (names, subjects, snippets, mailboxes,
/// settings), Geist Mono only for short capitalised labels, buttons, dates and counts.
public extension Font {
    /// Snippets, addresses and helper text.
    static var small: Font { .system(size: 12) }
    static var regular: Font { .system(size: 13) }
    static var strong: Font { .system(size: 13, weight: .medium) }
    /// Unread names.
    static var heavy: Font { .system(size: 13, weight: .semibold) }
    /// What an email says, read or written.
    static var message: Font { .system(size: 14) }
    static var heading: Font { .system(size: 15, weight: .semibold) }
    static var hero: Font { .system(size: 20, weight: .semibold) }

    /// Mono: chips, dates and counts.
    static var tiny: Font { Typeface.font(11, relativeTo: .subheadline) }
    /// Mono: buttons and section labels, in capitals.
    static var label: Font { Typeface.font(12, relativeTo: .callout) }
    /// Mono: pane titles, in capitals.
    static var title: Font { Typeface.font(14, .medium, relativeTo: .title3) }
}

/// Settings, with the names they're saved under.
public enum Prefs {
    public static let syncInterval = "syncInterval"
    public static let backgroundSync = "backgroundSync"
    public static let notifications = "notifications"
    public static let dockBadge = "dockBadge"
    public static let remoteImages = "remoteImages"
    public static let markRead = "markRead"
    public static let signature = "signature"
    static let listWidth = "listWidth"

    public static func register(_ defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            syncInterval: 5, backgroundSync: true, notifications: true, dockBadge: true, remoteImages: false, markRead: true, signature: "",
        ])
    }
}

/// A flat rectangle with a hairline around it.
struct Boxed: ViewModifier {
    var fill = Palette.surface
    var border = Palette.hairline

    func body(content: Content) -> some View {
        content
            .background(fill, in: RoundedRectangle(cornerRadius: Metrics.radius))
            .overlay(RoundedRectangle(cornerRadius: Metrics.radius).strokeBorder(border))
    }
}

extension View {
    func boxed(_ fill: Color = Palette.surface, border: Color = Palette.hairline) -> some View { modifier(Boxed(fill: fill, border: border)) }
}

struct Hairline: View {
    var body: some View { Palette.hairline.frame(height: 1).accessibilityHidden(true) }
}

/// Every button: a flat rectangle with a capitalised label.
public struct FlatButtonStyle: ButtonStyle {
    public enum Kind { case regular, primary, destructive, plain, icon }
    var kind: Kind
    public init(_ kind: Kind = .regular) { self.kind = kind }

    public func makeBody(configuration: Configuration) -> some View { Face(kind: kind, configuration: configuration) }

    private struct Face: View {
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false
        let kind: Kind
        let configuration: Configuration

        var body: some View {
            let isLit = isEnabled && (isHovered || configuration.isPressed)
            let shape = RoundedRectangle(cornerRadius: Metrics.radius)
            configuration.label
                .font(.label)
                .textCase(.uppercase)
                .lineLimit(1)
                .foregroundStyle(text)
                .padding(.horizontal, kind == .icon ? 0 : 12)
                .frame(minWidth: kind == .icon ? Metrics.controlHeight : nil, minHeight: Metrics.controlHeight)
                .background(isLit ? litFill : fill, in: shape)
                .overlay { if hasBorder { shape.strokeBorder(Palette.hairline) } }
                .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
                .contentShape(shape)
                .onHover { isHovered = $0 }
        }

        private var hasBorder: Bool { kind == .regular || kind == .destructive }
        private var text: Color {
            switch kind {
            case .primary: Palette.ground
            case .destructive: Palette.bad
            default: Palette.ink
            }
        }
        private var fill: Color {
            switch kind {
            case .primary: Palette.ink
            case .plain, .icon: .clear
            default: Palette.surface
            }
        }
        private var litFill: Color { kind == .primary ? Palette.inkHover : Palette.fill }
    }
}

extension ButtonStyle where Self == FlatButtonStyle {
    static var flat: FlatButtonStyle { FlatButtonStyle() }
    static func flat(_ kind: FlatButtonStyle.Kind) -> FlatButtonStyle { FlatButtonStyle(kind) }
}

/// An icon button for the headers.
struct BarButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    init(_ title: String, symbol: String, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 14)) }
            .buttonStyle(.flat(.icon))
            .help(title)
            .accessibilityLabel(title)
    }
}

struct BarMenu<Content: View, Label: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @ViewBuilder var label: Label

    var body: some View {
        Menu { content } label: { label }
            .menuStyle(.button)
            .buttonStyle(.flat(.icon))
            .menuIndicator(.hidden)
            .fixedSize()
            .help(title)
            .accessibilityLabel(title)
    }
}

/// A pop-up menu that looks like the other buttons.
struct FlatPicker<Value: Hashable, Options: View>: View {
    let title: String
    let current: String
    @Binding var selection: Value
    @ViewBuilder var options: Options

    var body: some View {
        Menu {
            Picker(title, selection: $selection) { options }.pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 8) {
                Text(current).font(.regular).textCase(nil).truncationMode(.middle)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .medium)).foregroundStyle(Palette.tertiary)
            }
        }
        .menuStyle(.button)
        .buttonStyle(.flat)
        .menuIndicator(.hidden)
        .accessibilityLabel(title)
        .accessibilityValue(current)
    }
}

/// A square switch, orange when on.
struct FlatSwitchStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var showsMarks

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 16) {
                configuration.label
                RoundedRectangle(cornerRadius: Metrics.radius)
                    .fill(configuration.isOn ? Palette.accent : Palette.fill)
                    .overlay(RoundedRectangle(cornerRadius: Metrics.radius).strokeBorder(configuration.isOn ? .clear : Palette.tertiary))
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(configuration.isOn ? Color.white : Palette.tertiary)
                            .overlay { if showsMarks, configuration.isOn { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Palette.accent) } }
                            .frame(width: 14, height: 14)
                            .padding(3)
                    }
                    .frame(width: 36, height: 20)
                    .animation(reduceMotion ? nil : .snappy(duration: 0.15), value: configuration.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// A key cap, such as ⌘ or F.
struct KeyCap: View {
    let key: String
    init(_ key: String) { self.key = key }

    var body: some View {
        Text(key).font(.tiny).foregroundStyle(Palette.tertiary)
            .frame(width: 18, height: 18)
            .background(Palette.fill, in: RoundedRectangle(cornerRadius: Metrics.radius))
            .accessibilityHidden(true)
    }
}

/// Grey text in an empty field. The field's own prompt takes the colour of typed text.
struct Placeholder: ViewModifier {
    let text: String
    let isShown: Bool

    func body(content: Content) -> some View {
        content.background(alignment: .leading) {
            if isShown { Text(text).foregroundStyle(Palette.tertiary).lineLimit(1).accessibilityHidden(true) }
        }
    }
}

extension View {
    func placeholder(_ text: String, isShown: Bool) -> some View { modifier(Placeholder(text: text, isShown: isShown)) }
}

/// A one-line text field on a flat rectangle.
struct FlatField: ViewModifier {
    var isFocused = false

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.regular)
            .padding(.horizontal, 10)
            .frame(height: 34)
            .boxed(border: isFocused ? Palette.accent : Palette.hairline)
    }
}

struct SearchField: View {
    @Binding var text: String
    let label: String
    var isBusy = false
    /// Shown while the field is empty.
    var keys: [String] = []
    var focus: FocusState<Bool>.Binding
    var onSubmit: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(Palette.tertiary).accessibilityHidden(true)
            TextField(label, text: $text, prompt: Text(verbatim: ""))
                .textFieldStyle(.plain)
                .placeholder("Search", isShown: text.isEmpty)
                .font(.regular)
                .foregroundStyle(Palette.ink)
                .focused(focus)
                .onSubmit(onSubmit)
                .onExitCommand { text = ""; focus.wrappedValue = false }
                .accessibilityLabel(label)
            if isBusy {
                ProgressView().controlSize(.small).frame(width: 18).accessibilityLabel("Searching")
            } else if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).frame(width: 18, height: 18).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.secondary)
                    .accessibilityLabel("Clear search")
            } else if !keys.isEmpty {
                HStack(spacing: 4) { ForEach(keys, id: \.self) { KeyCap($0) } }
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 7)
        .frame(height: 34)
        .boxed(border: focus.wrappedValue ? Palette.accent : Palette.hairline)
        .contentShape(Rectangle())
        .onTapGesture { focus.wrappedValue = true }
    }
}

/// An icon, a title and one sentence, centred in its pane.
struct EmptyState<Actions: View>: View {
    let symbol: String
    let title: String
    var message: String?
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(Palette.accentText)
                .frame(width: 44, height: 44)
                .background(Palette.fill)
                .overlay(CornerMarks().stroke(Palette.accent, lineWidth: 1))
                .padding(.bottom, 4)
                .accessibilityHidden(true)
            Text(title).font(.strong).foregroundStyle(Palette.ink).multilineTextAlignment(.center)
            if let message { Text(message).font(.small).lineSpacing(3).foregroundStyle(Palette.secondary).multilineTextAlignment(.center).frame(maxWidth: 320) }
            actions.buttonStyle(.flat).padding(.top, 6)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension EmptyState where Actions == EmptyView {
    init(symbol: String, title: String, message: String? = nil) {
        self.init(symbol: symbol, title: title, message: message) { EmptyView() }
    }
}

/// The four corners of a rectangle.
struct CornerMarks: Shape {
    var length: CGFloat = 5

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: 0.5, dy: 0.5)
        var path = Path()
        for (x, dx) in [(r.minX, length), (r.maxX, -length)] {
            for (y, dy) in [(r.minY, length), (r.maxY, -length)] {
                path.move(to: CGPoint(x: x + dx, y: y))
                path.addLine(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x, y: y + dy))
            }
        }
        return path
    }
}

extension EnvironmentValues {
    /// Set inside selected rows, where grey chips need to be lighter than the row to show.
    @Entry var isOnFill = false
}

/// Someone's initials in a plain square. Unread mail fills it with orange.
struct Avatar: View {
    @Environment(\.isOnFill) private var isOnFill
    let initials: String
    var isUnread = false

    var body: some View {
        Text(initials)
            .font(Typeface.font(12, .medium))
            .foregroundStyle(Palette.accentText)
            .frame(width: Metrics.avatar, height: Metrics.avatar)
            .background(isUnread ? Palette.accentFill : isOnFill ? Palette.ground : Palette.fill, in: RoundedRectangle(cornerRadius: Metrics.radius))
            .accessibilityHidden(true)
    }
}

/// Where something is: "SUPPORT → URGENT" on one grey strip.
struct PathChip: View {
    struct Part: Hashable {
        let text: String
        var color: Color?
    }

    @Environment(\.isOnFill) private var isOnFill
    let parts: [Part]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                if index > 0 { Image(systemName: "arrow.right").font(.system(size: 9)).foregroundStyle(Palette.tertiary) }
                HStack(spacing: 5) {
                    if let color = part.color { Rectangle().fill(color).frame(width: 6, height: 6) }
                    Text(part.text)
                        // An address in capitals is hard to read.
                        .font(part.text.contains("@") ? .system(size: 11) : .tiny)
                        .textCase(part.text.contains("@") ? nil : .uppercase)
                        .foregroundStyle(Palette.secondary).lineLimit(1).truncationMode(.middle)
                }
                .layoutPriority(index == 0 ? 0 : 1)
            }
        }
        .padding(.horizontal, 7)
        .frame(height: 20)
        .background(isOnFill ? Palette.ground : Palette.fill, in: RoundedRectangle(cornerRadius: Metrics.radius))
        .accessibilityElement()
        .accessibilityLabel(parts.map(\.text).joined(separator: ", "))
    }
}

/// A number or a word on orange.
struct Badge: View {
    let text: String

    var body: some View {
        Text(text).font(.tiny).foregroundStyle(Palette.accentText).lineLimit(1).fixedSize()
            .padding(.horizontal, 6)
            .frame(height: 20)
            .background(Palette.accentFill, in: RoundedRectangle(cornerRadius: Metrics.radius))
    }
}

extension Date {
    /// Short enough for a list row: the time today, otherwise the day.
    var listLabel: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(self) { return formatted(date: .omitted, time: .shortened) }
        if calendar.isDate(self, equalTo: .now, toGranularity: .year) { return formatted(.dateTime.month(.abbreviated).day()) }
        return formatted(date: .numeric, time: .omitted)
    }
}
