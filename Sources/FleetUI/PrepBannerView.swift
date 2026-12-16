import FleetModel
import SwiftUI

/// The banners across the top of the window for meetings whose prep is due, stacked when more
/// than one is due: the meeting, its time and who is on it, with View, two snoozes and Dismiss.
struct PrepBannersView: View {
    let model: BoardModel

    var body: some View {
        if !model.prepBanners.isEmpty {
            VStack(spacing: 8) {
                ForEach(model.prepBanners, id: \.key) { meeting in
                    PrepBannerView(meeting: meeting) { model.onPrepBanner($0, meeting) }
                }
            }
            .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 4)
        }
    }
}

private struct PrepBannerView: View {
    let meeting: PrepMeeting
    let act: (PrepBannerAction) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "calendar.badge.clock").font(.system(size: Fonts.size(17))).foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(meeting.name) at \(meeting.start.formatted(date: .omitted, time: .shortened))")
                    .font(Fonts.section).foregroundStyle(Color.primary).lineLimit(1)
                if let who = meeting.who {
                    Text(who).font(Fonts.small).foregroundStyle(Color.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Button("View") { act(.view) }.buttonStyle(.glassProminent)
            Button("Snooze 5 min") { act(.snooze(5)) }.buttonStyle(.glass)
            Button("Snooze 10 min") { act(.snooze(10)) }.buttonStyle(.glass)
            Button("Dismiss") { act(.dismiss) }.buttonStyle(.borderless).foregroundStyle(.secondary)
        }
        .controlSize(.regular)
        .padding(.horizontal, 16).padding(.vertical, 8)
        .glassEffect(.regular.tint(Color.accentColor.opacity(0.25)), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Prep due: \(meeting.name)")
    }
}
