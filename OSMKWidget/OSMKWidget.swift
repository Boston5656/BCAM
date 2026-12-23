import WidgetKit
import SwiftUI
import AppIntents

struct OSMKEntry: TimelineEntry {
    let date: Date
    let cfg: OSMKConfig
}

struct OSMKProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> OSMKEntry { OSMKEntry(date: Date(), cfg: OSMKConfig()) }
    func snapshot(for configuration: OSMKConfig, in context: Context) async -> OSMKEntry { OSMKEntry(date: Date(), cfg: configuration) }
    func timeline(for configuration: OSMKConfig, in context: Context) async -> Timeline<OSMKEntry> {
        let tg = context.family == .systemLarge ? "L" : context.family == .systemMedium ? "M" : "S"
        OSMKShare.log(tg, "TIMELINE \(Int(context.displaySize.width)) \(Int(context.displaySize.height))")
        // one still picture per minute for the next hour; iOS asks again after that
        let now = Date(), start = Date(timeIntervalSinceReferenceDate: (now.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60)
        // Only what moves with the minute gets a picture per minute, and never more than 30 at once: each picture is drawn
        // ahead of time, and a widget has little memory and time for that.
        let c = configuration
        let mods: [WModule] = c.layout == .wide ? [c.left] : [c.left, c.right]
        let moving = c.base == .earth || mods.contains(.clock) || mods.contains(.golden) || mods.contains(.sun) || (c.layout == .wide && c.wide == .sunWide)
        guard moving else { return Timeline(entries: [OSMKEntry(date: now, cfg: c)], policy: .after(now.addingTimeInterval(1800))) }
        let n = context.family == .systemLarge ? 6 : 10
        let entries = (0..<n).map { OSMKEntry(date: start.addingTimeInterval(Double($0) * 60), cfg: c) }
        return Timeline(entries: entries, policy: .atEnd)
    }
}

struct OSMKWidgetView: View {
    var entry: OSMKEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        GeometryReader { g in
            if let img = WidgetRender.picture(size: g.size, family: family, cfg: entry.cfg, date: entry.date, scale: family == .systemLarge ? 1.5 : 2) {
                Image(decorative: img, scale: family == .systemLarge ? 1.5 : 2).resizable().frame(width: g.size.width, height: g.size.height)
            } else {
                Text("OSUMIKA").font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black)
            }
        }
        .containerBackground(for: .widget) { Color(cgColor: CGColor(srgbRed: WColour(hex: entry.cfg.shell.colours[0]).r,
                                                                    green: WColour(hex: entry.cfg.shell.colours[0]).g,
                                                                    blue: WColour(hex: entry.cfg.shell.colours[0]).b, alpha: 1)) }
    }
}

struct OSMKWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "OSMKWidget", intent: OSMKConfig.self, provider: OSMKProvider()) { entry in
            OSMKWidgetView(entry: entry)
        }
        .configurationDisplayName("OSUMIKA")
        .description("Clock, sun, golden hour, calendar, earth and your newest photo, on a dot-matrix screen.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

@main
struct OSMKWidgetBundle: WidgetBundle {
    var body: some Widget { OSMKWidget() }
}
