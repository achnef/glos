import ActivityKit
import GlosCore
import SwiftUI
import WidgetKit

@main
struct GlosWidgets: WidgetBundle {
    var body: some Widget {
        SessionLiveActivity()
    }
}

private let cobalt = Color(DesignTokens.Colors.listen)

/// "Glosay is ready" on the Lock Screen and in the Dynamic Island, with an End button.
struct SessionLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: GlosSessionAttributes.self) { _ in
            HStack(spacing: 12) {
                Image(systemName: "mic.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(cobalt, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Głosay jest gotowy", "Glosay is ready")).font(.headline)
                    Text(L("Przytrzymaj mikrofon na klawiaturze Głosay", "Hold the mic on the Glosay keyboard"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button(intent: EndSessionIntent()) {
                    Text(L("Wyłącz", "Turn off")).font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .tint(.secondary)
            }
            .padding(16)
            .activityBackgroundTint(Color(.systemBackground).opacity(0.9))
        } dynamicIsland: { _ in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "mic.fill").foregroundStyle(cobalt).font(.title2)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(L("Głosay jest gotowy", "Glosay is ready")).font(.headline)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Button(intent: EndSessionIntent()) {
                        Image(systemName: "xmark.circle.fill").font(.title2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("Wyłącz Głosay", "Turn off Glosay"))
                }
            } compactLeading: {
                Image(systemName: "mic.fill").foregroundStyle(cobalt)
            } compactTrailing: {
                Text(L("Głosay", "Glosay")).font(.caption2.weight(.semibold))
            } minimal: {
                Image(systemName: "mic.fill").foregroundStyle(cobalt)
            }
        }
    }
}
