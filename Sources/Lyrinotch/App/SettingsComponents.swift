import SwiftUI
import LyrinotchCore

// Hallmark 2.0 · app settings · Ribbon · full redesign
enum SettingsTheme {
    static let pageInset: CGFloat = 30
    static let pageWidth: CGFloat = 760
    static let rowHeight: CGFloat = 32
    static let sectionSpacing: CGFloat = 25

    static let title = Font.system(size: 25, weight: .semibold)
    static let section = Font.system(size: 15, weight: .semibold)
    static let body = Font.system(size: 13)
    static let detail = Font.system(size: 12)
    static let navigation = Font.system(size: 12, weight: .medium)
    static let navigationIcon = Font.system(size: 15, weight: .medium)
    static let shortcut = Font.system(size: 13, weight: .medium, design: .monospaced)

    static func accent(_ scheme: ColorScheme) -> Color { RibbonPalette.accent(scheme) }
    static func canvas(_ scheme: ColorScheme) -> Color { RibbonPalette.canvas(scheme) }
    static func surface(_ scheme: ColorScheme) -> Color { RibbonPalette.surface(scheme) }
    static func secondary(_ scheme: ColorScheme) -> Color { RibbonPalette.secondary(scheme) }
    static let rule = RibbonPalette.rule
    static let hover = RibbonPalette.hover
    static let pressed = RibbonPalette.pressed
    static let warning = Color.orange
    static let error = Color.red
    static let success = Color.green
}

struct SettingsPage<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        SettingsScrollView {
            VStack(alignment: .leading, spacing: SettingsTheme.sectionSpacing) {
                Text(title)
                    .font(SettingsTheme.title)
                    .accessibilityAddTraits(.isHeader)
                content
            }
            .font(SettingsTheme.body)
            .frame(maxWidth: SettingsTheme.pageWidth, alignment: .leading)
            .padding(.horizontal, SettingsTheme.pageInset)
            .padding(.vertical, 22)
            .frame(maxWidth: .infinity, alignment: .top)
        }
    }
}

struct SettingsScrollView<Content: View>: View {
    @Environment(\.settingsFocus) private var destination
    @ViewBuilder var content: Content

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView { content }
                .task(id: destination) {
                    guard let destination else { return }
                    // A matching disclosure group may need to open before scrolling.
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    proxy.scrollTo(destination.sectionKey, anchor: .top)
                }
        }
    }
}

struct SettingsSection<Content: View>: View {
    var title: String?
    let content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let title {
                Text(title)
                    .font(SettingsTheme.section)
                    .accessibilityAddTraits(.isHeader)
            }

            Rectangle()
                .fill(SettingsTheme.rule)
                .frame(height: 1)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 6) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct SettingsRow<Leading: View, Trailing: View>: View {
    @ViewBuilder var label: Leading
    @ViewBuilder var control: Trailing

    var body: some View {
        HStack(spacing: 16) {
            label
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            Spacer(minLength: 0)
            control
        }
        .frame(minHeight: SettingsTheme.rowHeight)
    }
}

struct SettingsPicker<Selection: Hashable, Options: View>: View {
    let title: String
    @Binding var selection: Selection
    let options: Options

    init(_ title: String, selection: Binding<Selection>, @ViewBuilder options: () -> Options) {
        self.title = title
        self._selection = selection
        self.options = options()
    }

    var body: some View {
        SettingsRow {
            Text(title)
                .accessibilityHidden(true)
        } control: {
            Picker(title, selection: $selection) {
                options
            }
            .labelsHidden()
            .accessibilityLabel(Text(title))
            .frame(maxWidth: 350, alignment: .trailing)
        }
    }
}

struct SettingsToggle: View {
    let title: String
    @Binding var isOn: Bool

    init(_ title: String, isOn: Binding<Bool>) {
        self.title = title
        self._isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(title)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .frame(minHeight: SettingsTheme.rowHeight)
    }
}

enum SettingsHelpTone {
    case secondary
    case tertiary
    case warning
    case error
}

struct SettingsHelpText: View {
    let text: String
    var tone: SettingsHelpTone = .secondary
    @Environment(\.colorScheme) private var colorScheme

    init(_ text: String, tone: SettingsHelpTone = .secondary) {
        self.text = text
        self.tone = tone
    }

    @ViewBuilder
    var body: some View {
        switch tone {
        case .secondary, .tertiary:
            label.foregroundStyle(SettingsTheme.secondary(colorScheme))
        case .warning:
            label.foregroundStyle(SettingsTheme.warning)
        case .error:
            label.foregroundStyle(SettingsTheme.error)
        }
    }

    private var label: some View {
        Text(text)
            .font(SettingsTheme.detail)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct SettingsSliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double?

    init(
        _ title: String,
        value: Binding<Double>,
        in range: ClosedRange<Double>,
        step: Double? = nil
    ) {
        self.title = title
        self._value = value
        self.range = range
        self.step = step
    }

    var body: some View {
        SettingsRow {
            Text(title)
                .monospacedDigit()
                .accessibilityHidden(true)
        } control: {
            Group {
                if let step {
                    Slider(value: $value, in: range, step: step) { Text(title) }
                } else {
                    Slider(value: $value, in: range) { Text(title) }
                }
            }
            .labelsHidden()
            .accessibilityLabel(Text(title))
            .frame(minWidth: 130, idealWidth: 240, maxWidth: 280)
        }
    }
}
