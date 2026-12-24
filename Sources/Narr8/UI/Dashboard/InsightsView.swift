import SwiftUI

struct InsightsView: View {
    let model: ReaderModel
    @State private var period = 0

    var body: some View {
        let stats = model.usage.summary(days: [7, 30, 0][period])
        let wpm = stats.seconds >= 1 ? Int((Double(stats.words) * 60 / stats.seconds).rounded()) : 0
        let local = stats.byProvider[SpeechProvider.system.title, default: 0]
        VStack(alignment: .leading, spacing: 20) {
            TabLine(labels: ["Last 7 days", "Last 30 days", "All time"], active: $period)
                .padding(.bottom, 13)
            HStack(spacing: 16) {
                SheetCard {
                    VStack(alignment: .leading, spacing: 8) {
                        number(wpm.formatted())
                        Overline("Words per minute")
                        Spacer()
                        ZStack(alignment: .bottom) {
                            HalfGauge(value: min(1, Double(wpm) / 320))
                            VStack(spacing: 2) {
                                Text("Speed").foregroundStyle(Color.muted).font(.system(size: 11))
                                Text(model.settings.speed.speedLabel).font(.system(size: 17, weight: .semibold))
                            }.padding(.bottom, 1)
                        }.frame(height: 62).frame(maxWidth: .infinity)
                    }.frame(height: 142)
                }
                SheetCard {
                    VStack(alignment: .leading, spacing: 8) {
                        number(duration(stats.seconds))
                        Overline("Listening time")
                        Spacer()
                        Divider()
                        HStack {
                            Text("Sessions")
                            Spacer()
                            Text(stats.sessions.formatted()).fontWeight(.semibold)
                        }
                        HStack {
                            Text("Providers").help("Number of voice providers used")
                            Spacer()
                            Text(stats.byProvider.count.formatted()).fontWeight(.semibold)
                        }
                    }.frame(height: 142)
                }
                .frame(maxWidth: .infinity)
                SheetCard {
                    VStack(alignment: .leading, spacing: 6) {
                        number(stats.words.formatted())
                        Overline("Total words read").padding(.top, 2)
                        Spacer()
                        Divider()
                        HStack {
                            Text("On Mac").foregroundStyle(Color.lagoon)
                            Spacer()
                            Text("External").foregroundStyle(Color.muted)
                        }
                        GeometryReader { geo in
                            let percent = Double(local) / Double(max(stats.words, 1))
                            Capsule().fill(stats.words > 0 ? Color.aqua : Color.line)
                                .overlay(alignment: .leading) {
                                    Capsule().fill(Color.lagoon).frame(width: geo.size.width * percent)
                                }
                        }.frame(height: 13)
                        HStack {
                            Text(local.formatted())
                            Spacer()
                            Text((stats.words - local).formatted())
                        }.font(.system(size: 12, weight: .semibold))
                    }.frame(height: 142)
                }.frame(minWidth: 250)
            }
            HStack(spacing: 16) {
                SheetCard {
                    VStack(alignment: .leading, spacing: 14) {
                        if stats.words == 0 {
                            Text(model.usage.hasListeningHistory ? "No words in this period" : "Your first listen")
                                .font(.system(size: 20, weight: .semibold))
                            Spacer(minLength: 0)
                            Narr8Logo(artwork: .wordmark).frame(height: 46)
                                .frame(maxWidth: .infinity)
                            Spacer(minLength: 0)
                            Text("Press **\(model.shortcut.readLabel)** to read. Use the player’s dropdown to choose **Automatic** for the main passage or **Selected Text** for a highlight.")
                                .font(.system(size: 13)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 16) {
                                Button("Set up access") {
                                    model.settingsTab = 1
                                    model.section = .settings
                                }.buttonStyle(SolidStyle(secondary: true))
                                Button("Try pasted text") { model.section = .reader }
                                    .buttonStyle(.plain).foregroundStyle(Color.lagoon)
                            }
                        } else {
                            Text("Voice providers").font(.system(size: 20, weight: .semibold))
                            ForEach(stats.byProvider.sorted { $0.value > $1.value }, id: \.key) { name, count in
                                HStack {
                                    Text(name).lineLimit(1).frame(width: 99, alignment: .leading)
                                    GeometryReader { geo in
                                        RoundedRectangle(cornerRadius: 4).fill(Color.lagoon)
                                            .frame(width: max(4, geo.size.width * Double(count) / Double(stats.words)))
                                    }.frame(height: 18)
                                    Text(count.formatted()).monospacedDigit()
                                }
                            }
                            Spacer()
                        }
                    }.frame(maxWidth: .infinity, minHeight: 233, alignment: .topLeading)
                }
                SheetCard { ActivityCalendar(usage: model.usage).frame(minHeight: 233) }
            }.fixedSize(horizontal: false, vertical: true)
            HStack {
                Image(systemName: "lock").font(.system(size: 11))
                Text("Only daily totals are saved on this Mac.")
                Spacer()
                Button("Change voice") { model.section = .voices }.buttonStyle(.plain).foregroundStyle(Color.lagoon)
                Image(systemName: "chevron.right").font(.system(size: 10))
            }.font(.system(size: 12)).foregroundStyle(Color.muted)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            model.usage.refreshCalendar()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            model.usage.refreshCalendar()
        }
    }

    private func number(_ string: String) -> some View {
        Text(string).font(.system(size: 29, weight: .semibold))
            .tracking(-0.5).lineLimit(1).minimumScaleFactor(0.7).frame(height: 35)
    }

    private func duration(_ seconds: Double) -> String {
        let s = seconds > 0 ? max(1, Int(seconds.rounded())) : 0
        if s == 0 { return "0 min" }
        if s < 60 { return "\(s) sec" }
        if s < 3600 { return "\(s / 60) min" }
        return "\(s / 3600)h \(s / 60 % 60)m"
    }
}

struct HalfGauge: View {
    let value: Double
    var body: some View {
        Canvas { context, size in
            let radius = min(size.width / 2 - 6, size.height - 12)
            for (amount, color) in [(1.0, Color.line), (value, Color.lagoon)] where amount > 0 {
                var path = Path()
                path.addArc(center: CGPoint(x: size.width / 2, y: size.height - 6),
                            radius: max(1, radius), startAngle: .degrees(180),
                            endAngle: .degrees(180 + 180 * amount), clockwise: false)
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 12, lineCap: .round))
            }
        }
    }
}

private struct ActivityCalendar: View {
    let usage: UsageStore
    let calendar = Calendar.autoupdatingCurrent
    let weeks = 16

    var body: some View {
        let (today, days) = usage.activityDates(weeks: weeks)
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .lastTextBaseline) {
                Text("\(usage.streak) day streak").font(.system(size: 20, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer()
                Overline("Best  ·  \(usage.longestStreak) days")
            }
            Spacer(minLength: 0)
            HStack(alignment: .bottom, spacing: 4) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(0..<7) { index in
                        Text(["Su", "M", "Tu", "W", "Th", "F", "Sa"][index])
                            .fixedSize().frame(width: 15, height: 13, alignment: .leading)
                    }
                }.padding(.trailing, 3)
                ForEach(0..<weeks, id: \.self) { index in
                    let first = days[index * 7]
                    VStack(spacing: 4) {
                        Text(calendar.component(.day, from: first) <= 7 || index == 0 ?
                             first.formatted(.dateTime.month(.abbreviated)) : " ")
                            .fixedSize().frame(width: 12, alignment: .leading).padding(.bottom, 3)
                        ForEach(0..<7) { weekday in
                            let date = days[index * 7 + weekday]
                            let count = usage.words(on: date)
                            RoundedRectangle(cornerRadius: 3)
                                .fill(count == 0 ? Color.line : Color.lagoon.opacity(min(1, 0.25 + Double(count) / 1100)))
                                .overlay(RoundedRectangle(cornerRadius: 3)
                                    .strokeBorder(date == today ? Color.lagoon : Color.clear, lineWidth: 1))
                                .frame(height: 13)
                                .opacity(date > today ? 0 : 1)
                                .help("\(date.formatted(date: .abbreviated, time: .omitted)) · \(count) words")
                        }
                    }
                }
            }.font(.system(size: 10)).foregroundStyle(Color.muted)
            Spacer(minLength: 0)
            HStack(spacing: 5) {
                Text("Less")
                ForEach(1...4, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2).fill(Color.lagoon.opacity(Double(i) / 4)).frame(width: 12, height: 12)
                }
                Text("More")
                Spacer()
                Text("Last 16 weeks")
            }.font(.system(size: 11)).foregroundStyle(Color.muted)
        }
    }
}
