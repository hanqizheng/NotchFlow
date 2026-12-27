import AppKit
import NotchFlowCore
import SwiftUI

// MARK: - Native Liquid Glass (macOS 26+) & Translucent Backdrop Components

struct SettingsWindowBackdropView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .active
        view.autoresizingMask = [.width, .height]
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct LiquidGlassCapsuleModifier: ViewModifier {
    var fallbackOpacity: Double = 0.08
    var interactive: Bool = false

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            if interactive {
                content.glassEffect(.regular.interactive(), in: .capsule)
            } else {
                content.glassEffect(.regular, in: .capsule)
            }
        } else {
            content.background(
                Capsule()
                    .fill(Color.white.opacity(fallbackOpacity))
            )
        }
        #else
        content.background(
            Capsule()
                .fill(Color.white.opacity(fallbackOpacity))
        )
        #endif
    }
}

struct SettingsSectionLabel: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white.opacity(0.6))
            .padding(.leading, 4)
            .padding(.bottom, -6)
            .id(title)
    }
}

extension View {
    func settingsCardSurface(opacity: Double = 0.045) -> some View {
        let outline = RoundedRectangle(cornerRadius: 12, style: .continuous)
        // Clip the entire stack once so full-width row highlights meet at straight seams.
        return self
            .background { Color.white.opacity(opacity) }
            .clipShape(outline)
            .contentShape(.interaction, outline)
    }
}

struct SettingsCardGroup<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            content()
        }
        .settingsCardSurface()
    }
}

struct SettingsRowDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.06))
            .frame(height: 1)
            .padding(.leading, 50)
    }
}

struct SelectableOptionRow: View {
    let title: String
    let subtitle: String
    let selected: Bool
    let accent: Color
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(selected ? accent.opacity(0.22) : Color.white.opacity(0.08))
                        .frame(width: 20, height: 20)
                    if selected {
                        Circle()
                            .fill(accent)
                            .frame(width: 9, height: 9)
                    }
                }
                .frame(width: 24)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: selected ? .semibold : .medium))
                        .foregroundStyle(.white)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background {
                if selected { Color.white.opacity(0.04) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .id(title)
    }
}

struct SettingsRow<Accessory: View>: View {
    let icon: String
    let title: String
    let subtitle: String
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 24, height: 24)
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 10)

            accessory()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .id(title)
    }
}

struct StatusChip: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(
                Capsule().fill(color.opacity(0.14))
            )
    }
}

struct RaycastPillButtonStyle: ButtonStyle {
    var emphasized: Bool = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(isEnabled ? (configuration.isPressed ? 0.72 : 0.94) : 0.44))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            label
                .glassEffect(
                    emphasized
                        ? .regular.tint(Color.white.opacity(0.14)).interactive()
                        : .regular.interactive(),
                    in: .capsule
                )
        } else {
            label
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            emphasized
                                ? Color.white.opacity(configuration.isPressed ? 0.22 : 0.16)
                                : Color.white.opacity(configuration.isPressed ? 0.16 : 0.10)
                        )
                )
        }
        #else
        label
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        emphasized
                            ? Color.white.opacity(configuration.isPressed ? 0.22 : 0.16)
                            : Color.white.opacity(configuration.isPressed ? 0.16 : 0.10)
                    )
            )
        #endif
    }
}

// MARK: - Interactive Shortcut Recorder

struct ShortcutRecorderButton: View {
    @Binding var binding: ShortcutBinding
    let language: AppLanguage
    let action: GlobalHotKeyManager.Action
    @Binding var recording: GlobalHotKeyManager.Action?
    private var isRecording: Bool { recording == action }
    @State private var monitor: Any?

    var body: some View {
        Button {
            if isRecording {
                stopRecording()
            } else {
                startRecording()
            }
        } label: {
            Text(isRecording ? L10n.recordingPrompt(language) : binding.displayLabel)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(isRecording ? Color(red: 0.34, green: 0.80, blue: 1.0) : .white)
                .padding(.horizontal, 11)
                .padding(.vertical, 5.5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isRecording ? Color(red: 0.24, green: 0.62, blue: 0.98).opacity(0.22) : Color.white.opacity(0.12))
                )
        }
        .buttonStyle(.plain)
        .onDisappear { stopRecording() }
        .onChange(of: recording) { _, current in
            if current != action { stopRecording() }
        }
        .onChange(of: binding.isEnabled) { _, enabled in
            if !enabled { stopRecording() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            if isRecording { stopRecording() }
        }
    }

    private func startRecording() {
        recording = action
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard isRecording, binding.isEnabled else { return event }
            if event.keyCode == 53 {
                stopRecording()
                return nil
            }
            if let captured = GlobalHotKeyManager.binding(from: event) {
                binding = captured
                stopRecording()
                return nil
            }
            return event
        }
    }

    private func stopRecording() {
        if isRecording { recording = nil }
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}
