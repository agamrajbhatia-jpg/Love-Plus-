import WidgetKit
import SwiftUI

private let appGroupId = "group.com.loveplus.widgets"

// MARK: - Partner Status Entry & Provider
struct StatusEntry: TimelineEntry {
    let date: Date
    let partnerName: String
    let statusEmoji: String
    let statusText: String
    let liveDistance: String
}

struct StatusProvider: TimelineProvider {
    func placeholder(in context: Context) -> StatusEntry {
        StatusEntry(
            date: Date(),
            partnerName: "Partner",
            statusEmoji: "💖",
            statusText: "Waiting for sync...",
            liveDistance: "-- km away"
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (StatusEntry) -> Void) {
        completion(loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StatusEntry>) -> Void) {
        let entry = loadEntry()
        completion(Timeline(entries: [entry], policy: .never))
    }

    private func loadEntry() -> StatusEntry {
        let prefs = UserDefaults(suiteName: appGroupId)
        let name = prefs?.string(forKey: "partner_name") ?? "Partner"
        let emoji = prefs?.string(forKey: "partner_status_emoji") ?? "💖"
        let text = prefs?.string(forKey: "partner_status_text") ?? "Waiting for sync..."
        let dist = prefs?.string(forKey: "live_distance") ?? "-- km away"
        return StatusEntry(
            date: Date(),
            partnerName: name.isEmpty ? "Partner" : name,
            statusEmoji: emoji.isEmpty ? "💖" : emoji,
            statusText: text.isEmpty ? "Waiting for sync..." : text,
            liveDistance: dist.isEmpty ? "-- km away" : dist
        )
    }
}

// MARK: - Partner Scribble Entry & Provider
struct ScribbleEntry: TimelineEntry {
    let date: Date
    let imagePath: String?
    let senderBadge: String
}

struct ScribbleProvider: TimelineProvider {
    func placeholder(in context: Context) -> ScribbleEntry {
        ScribbleEntry(date: Date(), imagePath: nil, senderBadge: "from partner ❤️")
    }

    func getSnapshot(in context: Context, completion: @escaping (ScribbleEntry) -> Void) {
        completion(loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ScribbleEntry>) -> Void) {
        let entry = loadEntry()
        completion(Timeline(entries: [entry], policy: .never))
    }

    private func loadEntry() -> ScribbleEntry {
        let prefs = UserDefaults(suiteName: appGroupId)
        let rawPath = prefs?.string(forKey: "scribble_image_path")
        let safePath = (rawPath != nil && rawPath!.hasSuffix("/scribble_latest.png")) ? nil : rawPath
        let partnerName = prefs?.string(forKey: "partner_name")
        let badge = prefs?.string(forKey: "scribble_sender_text")
            ?? ((partnerName != nil && !partnerName!.isEmpty) ? "from \(partnerName!) ❤️" : "from partner ❤️")
        return ScribbleEntry(date: Date(), imagePath: safePath, senderBadge: badge)
    }
}

// MARK: - Views
struct StatusWidgetView: View {
    var entry: StatusProvider.Entry

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("💞 \(entry.partnerName)")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Spacer()
                Text("📍 \(entry.liveDistance)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(Color(red: 0.0, green: 0.96, blue: 0.83))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color(red: 0.0, green: 0.96, blue: 0.83).opacity(0.15))
                    .clipShape(Capsule())
            }

            HStack(spacing: 12) {
                Text(entry.statusEmoji)
                    .font(.system(size: 26))
                VStack(alignment: .leading, spacing: 2) {
                    Text("LIVE STATUS")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundColor(Color(red: 1.0, green: 0.46, blue: 0.63))
                    Text(entry.statusText)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(Color.white.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .containerBackground(for: .widget) {
            RadialGradient(
                gradient: Gradient(colors: [
                    Color(red: 0.165, green: 0.031, blue: 0.180),
                    Color(red: 0.071, green: 0.012, blue: 0.090)
                ]),
                center: .topLeading,
                startRadius: 10,
                endRadius: 260
            )
        }
    }
}

struct ScribbleWidgetView: View {
    var entry: ScribbleProvider.Entry

    var body: some View {
        ZStack(alignment: .bottom) {
            if let path = entry.imagePath,
               let uiImage = UIImage(contentsOfFile: path) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFit()
                    .padding(.init(top: 10, leading: 10, bottom: 34, trailing: 10))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 6) {
                    Text("✨🎨")
                        .font(.system(size: 26))
                    Text("ScribblePlus")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                    Text("Waiting for partner's note...")
                        .font(.system(size: 10.5))
                        .foregroundColor(Color(red: 1.0, green: 0.70, blue: 0.78).opacity(0.8))
                        .multilineTextAlignment(.center)
                }
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Text(entry.senderBadge)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(Color(red: 1.0, green: 0.369, blue: 0.620))
                .shadow(color: Color(red: 1.0, green: 0.165, blue: 0.427), radius: 8, x: 0, y: 0)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(Color(red: 0.071, green: 0.012, blue: 0.090).opacity(0.75))
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke(Color(red: 1.0, green: 0.369, blue: 0.620).opacity(0.45), lineWidth: 1)
                )
                .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .containerBackground(for: .widget) {
            RadialGradient(
                gradient: Gradient(colors: [
                    Color(red: 0.165, green: 0.031, blue: 0.180),
                    Color(red: 0.071, green: 0.012, blue: 0.090)
                ]),
                center: .topLeading,
                startRadius: 10,
                endRadius: 240
            )
        }
    }
}

struct StatusWidget: Widget {
    let kind: String = "StatusWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: StatusProvider()) { entry in
            StatusWidgetView(entry: entry)
        }
        .configurationDisplayName("Status & Distance")
        .description("Live partner status and real-time distance.")
        .supportedFamilies([.systemMedium, .accessoryRectangular])
        .contentMarginsDisabled()
    }
}

struct ScribbleWidget: Widget {
    let kind: String = "ScribbleWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ScribbleProvider()) { entry in
            ScribbleWidgetView(entry: entry)
        }
        .configurationDisplayName("ScribblePlus")
        .description("Live doodles sent by your partner.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
        .contentMarginsDisabled()
    }
}
