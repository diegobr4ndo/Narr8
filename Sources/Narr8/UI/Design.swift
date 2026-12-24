import SwiftUI

extension Color {
    private static func pair(_ light: Int, _ dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(value >> 16) / 255,
                           green: CGFloat(value >> 8 & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        })
    }
    static let paper = pair(0xFCFCFB, 0x1B1C1C)
    static let warm = pair(0xF5F4F1, 0x242524)
    static let line = pair(0xE7E4DC, 0x373936)
    static let ink = pair(0x1D1D1C, 0xF4F3EF)
    static let muted = pair(0x6D6C66, 0xAEADA6)
    static let lagoon = pair(0x155D5C, 0x79D2C3)
    static let aqua = pair(0x4BA99E, 0x429D8E)
    static let seaGlass = pair(0xD6EEE8, 0x203F3A)
    static let railActive = pair(0xEAE8E0, 0x3D403D)
}

struct SolidStyle: ButtonStyle {
    var secondary = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 15).frame(height: 34)
            .foregroundStyle(secondary ? Color.ink : Color.paper)
            .background(secondary ? Color.railActive : Color.lagoon,
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
    }
}

struct Overline: View {
    let label: String
    init(_ label: String) { self.label = label }
    var body: some View {
        Text(label.uppercased()).font(.system(size: 10.5, weight: .semibold))
            .tracking(0.92).foregroundStyle(Color.muted).lineLimit(1).minimumScaleFactor(0.78)
    }
}

struct SheetCard<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        content.padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.warm, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.line, lineWidth: 1))
    }
}

struct OptionLine<Control: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let control: Control
    init(_ title: String, _ detail: String = "", @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }
    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 14, weight: .medium))
                if !detail.isEmpty {
                    Text(detail).font(.system(size: 12)).foregroundStyle(Color.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            control
        }
    }
}

struct TabLine: View {
    let labels: [String]
    @Binding var active: Int
    var body: some View {
        HStack(spacing: 26) {
            ForEach(labels.indices, id: \.self) { index in
                Button { active = index } label: {
                    Text(labels[index]).font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(active == index ? Color.ink : Color.muted)
                        .padding(.bottom, 13)
                        .overlay(alignment: .bottom) {
                            if active == index { Rectangle().fill(Color.ink).frame(height: 2) }
                        }
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }.background(alignment: .bottom) { Rectangle().fill(Color.line).frame(height: 1) }
    }
}

struct MainView: View {
    @Bindable var model: ReaderModel

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 9) {
                Narr8Logo().frame(width: 34, height: 34)
                    .padding(.top, 55).padding(.bottom, 23)
                ForEach(SectionID.allCases, id: \.self) { item in
                    if item == .settings { Spacer() }
                    Button { model.section = item } label: {
                        Image(systemName: item.symbol).font(.system(size: 18, weight: .medium))
                            .frame(width: 42, height: 42).contentShape(Rectangle())
                            .background(model.section == item ? Color.railActive : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain).help(item.rawValue).accessibilityLabel(item.rawValue)
                    .accessibilityAddTraits(model.section == item ? .isSelected : [])
                }
            }.frame(width: 78).padding(.bottom, 25)
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    header
                    switch model.section {
                    case .insights: InsightsView(model: model)
                    case .reader: ReaderView(model: model)
                    case .voices: VoicesView(model: model)
                    case .accounts: ConnectionsView(model: model)
                    case .settings: PreferencesView(model: model)
                    }
                }
                .frame(maxWidth: 960, alignment: .leading)
                .padding(.horizontal, 50).padding(.top, 47).padding(.bottom, 42)
                .frame(maxWidth: .infinity)
            }
            .id(model.section)
            .scrollIndicators(.never)
            .background(Color.paper)
            .clipShape(RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Color.line))
            .padding([.vertical, .trailing], 10)
        }
        .font(.system(size: 13))
        .foregroundStyle(Color.ink)
        .tint(Color.lagoon)
        .background(Color.warm).ignoresSafeArea()
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text(model.section.rawValue).font(.system(size: 24, weight: .semibold)).tracking(-0.5)
            Spacer()
            Button {
                model.setOverlay(!model.overlayVisible)
            } label: {
                HStack(spacing: 7) {
                    if model.overlayVisible {
                        Image(systemName: "eye.slash")
                    } else {
                        Narr8Logo().frame(width: 15, height: 15).accessibilityHidden(true)
                    }
                    Text(model.overlayVisible ? "Hide player" : "Show player")
                    Text(model.shortcut.label).foregroundStyle(Color.muted)
                }.font(.system(size: 12, weight: .medium))
            }.buttonStyle(.plain).padding(.trailing, 6)
            Button { model.readScreen() } label: {
                Label(model.settings.readingMode.buttonTitle, systemImage: model.settings.readingMode.symbol)
            }.buttonStyle(SolidStyle())
        }
    }
}
