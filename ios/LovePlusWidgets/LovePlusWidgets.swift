import WidgetKit
import SwiftUI
import UIKit
import ImageIO

// Must match HomeWidgetService.appGroupId in lib/services/home_widget_service.dart
// and the App Group in Runner.entitlements / LovePlusWidgets.entitlements.
private let appGroupId = "group.com.agam.loveplus"

private let defaultMyEmoji = "\u{1F4AD}"       // 💭
private let defaultPartnerEmoji = "\u{2728}"   // ✨
private let pinEmoji = "\u{1F4CD}"             // 📍

// MARK: - Shared storage helpers

private enum WidgetStore {
    static var defaults: UserDefaults? { UserDefaults(suiteName: appGroupId) }

    /// First non-blank string among the keys. Ignores NSNull / non-string values
    /// so a bad write from the app can never crash the extension.
    static func string(_ keys: String..., ignoring ignored: Set<String> = []) -> String? {
        guard let d = defaults else { return nil }
        for key in keys {
            if let value = d.object(forKey: key) as? String {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty && !ignored.contains(trimmed) { return trimmed }
            }
        }
        return nil
    }

    static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupId)
    }
}

private extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }

    /// Parses Android-style "#RRGGBB" or "#AARRGGBB" strings (what the app saves).
    init?(androidHex raw: String?) {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        if s.hasPrefix("#") { s.removeFirst() }
        if s.lowercased().hasPrefix("0x") { s.removeFirst(2) }
        guard let value = UInt64(s, radix: 16) else { return nil }
        switch s.count {
        case 6:
            self.init(hex: UInt32(value))
        case 8:
            let a = Double((value >> 24) & 0xFF) / 255.0
            self.init(hex: UInt32(value & 0xFFFFFF), alpha: a)
        default:
            return nil
        }
    }
}

// MARK: - Availability helpers (app targets iOS 15)

private extension View {
    @ViewBuilder
    func widgetBackground<Background: View>(_ background: Background) -> some View {
        if #available(iOSApplicationExtension 17.0, *) {
            self.containerBackground(for: .widget) { background }
        } else {
            self.background(background)
        }
    }
}

private extension WidgetConfiguration {
    func contentMarginsDisabledIfAvailable() -> some WidgetConfiguration {
        if #available(iOSApplicationExtension 17.0, *) {
            return self.contentMarginsDisabled()
        } else {
            return self
        }
    }
}

// MARK: - Status & Distance

struct StatusEntry: TimelineEntry {
    let date: Date
    let user1Name: String
    let user1Initial: String
    let user1Status: String
    let user1Emoji: String
    let user2Name: String
    let user2Initial: String
    let user2Status: String
    let user2Emoji: String
    let distanceText: String

    var fillLevel: CGFloat {
        let has1 = StatusEntry.hasStatus(user1Status)
        let has2 = StatusEntry.hasStatus(user2Status)
        if has1 && has2 { return 0.94 }
        if has1 || has2 { return 0.5 }
        return 0
    }

    static func hasStatus(_ s: String) -> Bool {
        !s.isEmpty && s != "Not updated" && s != "No status"
    }

    static let placeholder = StatusEntry(
        date: Date(),
        user1Name: "You", user1Initial: "Y", user1Status: "Missing you", user1Emoji: defaultMyEmoji,
        user2Name: "Partner", user2Initial: "P", user2Status: "Not updated", user2Emoji: defaultPartnerEmoji,
        distanceText: "-- km apart"
    )
}

struct StatusProvider: TimelineProvider {
    func placeholder(in context: Context) -> StatusEntry { .placeholder }

    func getSnapshot(in context: Context, completion: @escaping (StatusEntry) -> Void) {
        completion(context.isPreview && WidgetStore.string("user1_name", "my_name") == nil ? .placeholder : loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StatusEntry>) -> Void) {
        // The app calls WidgetCenter.reloadTimelines (via HomeWidget.updateWidget)
        // whenever status or distance changes, so no polling is needed.
        completion(Timeline(entries: [loadEntry()], policy: .never))
    }

    private func initial(_ name: String, fallback: String) -> String {
        guard let first = name.trimmingCharacters(in: .whitespaces).first else { return fallback }
        return String(first).uppercased()
    }

    // Same keys and fallbacks as android/.../StatusWidgetProvider.kt
    private func loadEntry() -> StatusEntry {
        let placeholderStatus: Set<String> = ["Waiting for sync..."]
        let u1Name = WidgetStore.string("user1_name", "my_name") ?? "You"
        let u1Initial = WidgetStore.string("user1_initial") ?? initial(u1Name, fallback: "Y")
        let u1Status = WidgetStore.string("user1_status", "my_status_text", ignoring: placeholderStatus) ?? "Not updated"
        let u1Emoji = WidgetStore.string("user1_emoji", "my_status_emoji") ?? defaultMyEmoji

        let u2Name = WidgetStore.string("user2_name", "partner_name") ?? "Partner"
        let u2Initial = WidgetStore.string("user2_initial") ?? initial(u2Name, fallback: "P")
        let u2Status = WidgetStore.string("user2_status", "partner_status_text", ignoring: placeholderStatus) ?? "Not updated"
        let u2Emoji = WidgetStore.string("user2_emoji", "partner_status_emoji") ?? defaultPartnerEmoji

        var distance = WidgetStore.string("distance_text", "live_distance") ?? "-- km apart"
        distance = distance.replacingOccurrences(of: "away", with: "apart")
        distance = distance.replacingOccurrences(of: pinEmoji, with: "").trimmingCharacters(in: .whitespaces)
        if distance.isEmpty { distance = "-- km apart" }

        return StatusEntry(
            date: Date(),
            user1Name: u1Name, user1Initial: u1Initial, user1Status: u1Status, user1Emoji: u1Emoji,
            user2Name: u2Name, user2Initial: u2Initial, user2Status: u2Status, user2Emoji: u2Emoji,
            distanceText: distance
        )
    }
}

/// Deep rose glass card, matching widget_rose_glass_bg.xml.
private struct RoseGlassBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(hex: 0x2A0C1E), Color(hex: 0x200816), Color(hex: 0x160610)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [Color(hex: 0xFF4D8D, alpha: 0.25), Color(hex: 0xFF75A0, alpha: 0.08), .clear],
                center: UnitPoint(x: 0.5, y: 0.54),
                startRadius: 0,
                endRadius: 180
            )
        }
    }
}

private struct HeartShape: Shape {
    // Same heart as _GlassHeartLiquidPainter (48x48 space).
    func path(in rect: CGRect) -> Path {
        let s = rect.width / 48.0
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * s, y: rect.minY + y * s) }
        var path = Path()
        path.move(to: p(24, 15.5))
        path.addCurve(to: p(16.5, 12), control1: p(22.5, 13.8), control2: p(20, 12))
        path.addCurve(to: p(8.5, 23), control1: p(10.5, 12), control2: p(7.5, 17.5))
        path.addCurve(to: p(24, 40), control1: p(10, 29.5), control2: p(19.5, 35))
        path.addCurve(to: p(39.5, 23), control1: p(28.5, 35), control2: p(38, 29.5))
        path.addCurve(to: p(31.5, 12), control1: p(40.5, 17.5), control2: p(37.5, 12))
        path.addCurve(to: p(24, 15.5), control1: p(28, 12), control2: p(25.5, 13.8))
        path.closeSubpath()
        return path
    }
}

/// Static version of the Android glass heart vessel: empty, half or full.
private struct GlassHeart: View {
    let fillLevel: CGFloat
    let size: CGFloat

    var body: some View {
        let s = size / 48.0
        ZStack {
            Circle()
                .fill(fillLevel > 0 ? Color(hex: 0xFF2E7E, alpha: 0.22) : Color(hex: 0x9D4EDD, alpha: 0.12))
                .frame(width: 40 * s, height: 40 * s)
                .blur(radius: 4)
            HeartShape().fill(Color.white.opacity(0.15))
            if fillLevel > 0.01 {
                GeometryReader { geo in
                    let waterTop = (40.0 - 28.0 * fillLevel) * s
                    LinearGradient(
                        colors: [Color(hex: 0xFF75A0), Color(hex: 0xFF2E7E, alpha: 0.93)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(width: geo.size.width, height: geo.size.height - waterTop)
                    .offset(y: waterTop)
                }
                .mask(HeartShape())
            }
            HeartShape()
                .stroke(Color(hex: 0xFFE5EC, alpha: 0.6), style: StrokeStyle(lineWidth: 1.4 * s, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size)
    }
}

private struct ConnectorLine: View {
    var body: some View {
        LinearGradient(
            colors: [Color(hex: 0xFF4D8D, alpha: 0), Color(hex: 0xFF4D8D, alpha: 0.6), Color(hex: 0xFF4D8D, alpha: 0)],
            startPoint: .leading,
            endPoint: .trailing
        )
        .frame(width: 22, height: 2)
        .clipShape(Capsule())
    }
}

private struct PartnerColumn: View {
    let name: String
    let initial: String
    let status: String
    let emoji: String

    var body: some View {
        VStack(spacing: 2) {
            ZStack(alignment: .bottomTrailing) {
                Circle()
                    .fill(LinearGradient(colors: [Color(hex: 0xFF6B9D), Color(hex: 0xFF9E80)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(Circle().stroke(Color(hex: 0xFF8DA1), lineWidth: 2))
                    .overlay(
                        Text(initial)
                            .font(.system(size: 20, weight: .bold))
                            .foregroundColor(.white)
                    )
                    .shadow(color: Color(hex: 0xFF4D8D, alpha: 0.4), radius: 5)
                    .frame(width: 52, height: 52)
                Circle()
                    .fill(Color(hex: 0x2B091D))
                    .overlay(Circle().stroke(Color(hex: 0xFFB3C6, alpha: 0.5), lineWidth: 1))
                    .overlay(Text(emoji).font(.system(size: 11.5)))
                    .frame(width: 22, height: 22)
                    .offset(x: 2, y: 2)
            }
            .frame(width: 56, height: 56)
            .padding(.bottom, 4)

            Text(name)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Color(hex: 0xFFC2D4))
                .lineLimit(1)
            Text(status)
                .font(.system(size: 14, weight: .heavy))
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
    }
}

struct StatusWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: StatusEntry

    var body: some View {
        if #available(iOSApplicationExtension 16.0, *), family == .accessoryRectangular {
            lockScreen
        } else {
            homeScreen
        }
    }

    @available(iOSApplicationExtension 16.0, *)
    private var lockScreen: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("\(entry.user2Emoji) \(entry.user2Name)")
                .font(.headline)
                .lineLimit(1)
            Text(entry.user2Status)
                .font(.body)
                .lineLimit(1)
            Text("\(pinEmoji) \(entry.distanceText)")
                .font(.caption)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetBackground(Color.clear)
    }

    private var homeScreen: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text(pinEmoji).font(.system(size: 10))
                Text(entry.distanceText)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(Color(hex: 0xFFE5EC))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 3.5)
            .background(Capsule().fill(Color.white.opacity(0.15)))
            .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 1))

            Spacer(minLength: 4)

            HStack(alignment: .center, spacing: 0) {
                PartnerColumn(name: entry.user1Name, initial: entry.user1Initial,
                              status: entry.user1Status, emoji: entry.user1Emoji)
                HStack(spacing: 0) {
                    ConnectorLine()
                    GlassHeart(fillLevel: entry.fillLevel, size: 38)
                    ConnectorLine()
                }
                .padding(.bottom, 26)
                PartnerColumn(name: entry.user2Name, initial: entry.user2Initial,
                              status: entry.user2Status, emoji: entry.user2Emoji)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .widgetBackground(RoseGlassBackground())
    }
}

// MARK: - ScribblePlus

struct ScribbleEntry: TimelineEntry {
    let date: Date
    let image: UIImage?
    let canvasColor: Color?
    let senderName: String
}

struct ScribbleProvider: TimelineProvider {
    func placeholder(in context: Context) -> ScribbleEntry {
        ScribbleEntry(date: Date(), image: nil, canvasColor: nil, senderName: "Partner")
    }

    func getSnapshot(in context: Context, completion: @escaping (ScribbleEntry) -> Void) {
        completion(loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ScribbleEntry>) -> Void) {
        completion(Timeline(entries: [loadEntry()], policy: .never))
    }

    /// The app writes `scribble_<timestamp>.png` into the App Group container.
    /// Resolve by file name too, in case the container path changed between installs.
    private func resolveScribbleURL() -> URL? {
        guard let stored = WidgetStore.string("scribble_image_path") else { return nil }
        let fileName = (stored as NSString).lastPathComponent
        guard fileName.hasPrefix("scribble_"), fileName.hasSuffix(".png"),
              Int(fileName.dropFirst("scribble_".count).dropLast(".png".count)) != nil else {
            return nil
        }
        let direct = URL(fileURLWithPath: stored)
        if FileManager.default.fileExists(atPath: direct.path) { return direct }
        if let inGroup = WidgetStore.containerURL?.appendingPathComponent(fileName),
           FileManager.default.fileExists(atPath: inGroup.path) {
            return inGroup
        }
        return nil
    }

    /// Downsampled decode (widgets have a tight memory limit), like the Android provider.
    private func loadImage(at url: URL, maxDimension: CGFloat = 900) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
        ] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return UIImage(cgImage: cg)
    }

    private func loadEntry() -> ScribbleEntry {
        let image = resolveScribbleURL().flatMap { loadImage(at: $0) }
        let color = Color(androidHex: WidgetStore.string("scribble_canvas_color", "canvasColor", "bgColor"))
        let sender = WidgetStore.string("scribble_sender_name", "scribble_sender_text", "partner_name") ?? "Partner"
        return ScribbleEntry(date: Date(), image: image, canvasColor: color, senderName: sender)
    }
}

/// Matches bg_scribble_purple_glass.xml: violet glow, plum glass, orchid rim.
private struct PurpleGlassBackground: View {
    var body: some View {
        ZStack {
            Color(hex: 0x1C091E)
            RadialGradient(
                colors: [Color(hex: 0x9D4EDD, alpha: 0.25), Color(hex: 0xFF75A0, alpha: 0.08), .clear],
                center: .center,
                startRadius: 0,
                endRadius: 150
            )
        }
    }
}

private struct ScribbleHeartBadge: View {
    var body: some View {
        ZStack {
            Circle().fill(Color(hex: 0xFF75A0, alpha: 0.15)).frame(width: 44, height: 44)
            Circle()
                .fill(Color(hex: 0x140717, alpha: 0.85))
                .overlay(
                    Circle().stroke(
                        LinearGradient(colors: [Color(hex: 0xC77DFF), Color(hex: 0xFF75A0)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 1.2
                    )
                )
                .frame(width: 38, height: 38)
            Image(systemName: "heart")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Color(hex: 0xE0AAFF))
                .rotationEffect(.degrees(-10))
                .offset(x: -3, y: -1)
            Image(systemName: "heart")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Color(hex: 0xFF75A0))
                .rotationEffect(.degrees(8))
                .offset(x: 3, y: 2)
        }
    }
}

struct ScribbleWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: ScribbleEntry

    var body: some View {
        if #available(iOSApplicationExtension 16.0, *), family == .accessoryRectangular {
            lockScreen
        } else {
            homeScreen
        }
    }

    @available(iOSApplicationExtension 16.0, *)
    private var lockScreen: some View {
        HStack(spacing: 6) {
            if let image = entry.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text("from \(entry.senderName)")
                    .font(.caption)
                    .lineLimit(2)
            } else {
                Image(systemName: "heart")
                Text("Scribble?")
                    .font(.headline)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetBackground(Color.clear)
    }

    private var homeScreen: some View {
        ZStack(alignment: .bottomTrailing) {
            if let image = entry.image {
                // The PNG is the raw canvas (solid background + strokes). Fill the
                // card with the canvas colour so wide sizes letterbox seamlessly.
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 6) {
                    ScribbleHeartBadge()
                    Text("Scribble?")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(Color(hex: 0xFFE5EC, alpha: 0.85))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Text("LovePlus")
                .font(.system(size: 9.5, weight: .medium))
                .tracking(0.6)
                .foregroundColor(Color(hex: 0xFFE5EC, alpha: 0.3))
                .shadow(color: Color.black.opacity(0.2), radius: 1, x: 0, y: 1)
                .padding(.trailing, 14)
                .padding(.bottom, 11)
        }
        .widgetBackground(cardBackground)
    }

    @ViewBuilder
    private var cardBackground: some View {
        if entry.image != nil, let canvas = entry.canvasColor {
            canvas
        } else {
            PurpleGlassBackground()
        }
    }
}

// MARK: - Widgets

private func families(_ home: [WidgetFamily]) -> [WidgetFamily] {
    if #available(iOSApplicationExtension 16.0, *) {
        return home + [.accessoryRectangular]
    }
    return home
}

struct StatusWidget: Widget {
    // Must match HomeWidgetService.statusWidgetIOS
    let kind: String = "StatusWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: StatusProvider()) { entry in
            StatusWidgetView(entry: entry)
        }
        .configurationDisplayName("Status & Distance")
        .description("You and your partner's live status and distance.")
        .supportedFamilies(families([.systemMedium]))
        .contentMarginsDisabledIfAvailable()
    }
}

struct ScribbleWidget: Widget {
    // Must match HomeWidgetService.scribbleWidgetIOS
    let kind: String = "ScribbleWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ScribbleProvider()) { entry in
            ScribbleWidgetView(entry: entry)
        }
        .configurationDisplayName("ScribblePlus")
        .description("Live doodles sent by your partner.")
        .supportedFamilies(families([.systemSmall, .systemMedium, .systemLarge]))
        .contentMarginsDisabledIfAvailable()
    }
}

@main
struct LovePlusWidgetsBundle: WidgetBundle {
    var body: some Widget {
        StatusWidget()
        ScribbleWidget()
    }
}
