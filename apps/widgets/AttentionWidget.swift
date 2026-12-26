import SharedStorage
import SwiftUI
import WidgetKit

/// Shows how many threads wait for you. It reads the count the app last saved and makes no requests.
struct AttentionEntry: TimelineEntry {
    let date: Date
    /// Nil until the app has saved a count, or when signing left out the app group they share.
    let count: Int?
}

struct AttentionProvider: TimelineProvider {
    private var entry: AttentionEntry {
        AttentionEntry(date: .now, count: FileCache.standard().load("attention"))
    }

    func placeholder(in context: Context) -> AttentionEntry { AttentionEntry(date: .now, count: 0) }
    func getSnapshot(in context: Context, completion: @escaping (AttentionEntry) -> Void) { completion(entry) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<AttentionEntry>) -> Void) {
        completion(Timeline(entries: [entry], policy: .never))
    }
}

struct AttentionView: View {
    @Environment(\.widgetFamily) private var family
    let entry: AttentionEntry

    private var text: String {
        switch entry.count {
        case nil: "Open Wrist"
        case 0: "All clear"
        case 1: "1 thread waiting"
        case let count?: "\(count) threads waiting"
        }
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryInline: Label(text, systemImage: "text.bubble")
            case .accessoryRectangular:
                VStack(alignment: .leading) {
                    Label("Threads", systemImage: "text.bubble.fill").font(.headline).widgetAccentable()
                    Text(text).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            case .accessoryCorner:
                Image(systemName: "text.bubble.fill").font(.title2).widgetAccentable().widgetLabel(text)
            default:
                ZStack {
                    AccessoryWidgetBackground()
                    if let count = entry.count, count > 0 {
                        Text(count, format: .number).font(.system(.title2, design: .rounded, weight: .semibold)).widgetAccentable()
                    } else {
                        Image(systemName: "text.bubble").font(.title3)
                    }
                }
            }
        }
        .containerBackground(.clear, for: .widget)
        .accessibilityLabel(text)
        .widgetURL(URL(string: "wrist://inbox"))
    }
}

@main
struct AttentionWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "attention", provider: AttentionProvider()) { AttentionView(entry: $0) }
            .configurationDisplayName("Threads waiting")
            .description("Threads that need your input.")
            .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryInline, .accessoryRectangular])
    }
}
