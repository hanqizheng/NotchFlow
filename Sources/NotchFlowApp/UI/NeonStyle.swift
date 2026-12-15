import NotchFlowCore
import SwiftUI

enum NeonPalette {
    static let runningCyan = Color(red: 0.16, green: 0.78, blue: 0.96)
    static let waitingAmber = Color(red: 1.0, green: 0.64, blue: 0.12)
    static let succeededEmerald = Color(red: 0.2, green: 0.84, blue: 0.52)
    static let failedCoral = Color(red: 0.96, green: 0.3, blue: 0.42)
    static let cancelledAmber = Color(red: 0.94, green: 0.72, blue: 0.26)
    static let idleSlate = Color(red: 0.58, green: 0.64, blue: 0.72)

    static func color(for status: WorkflowStatus, customAccentHex: String?) -> Color {
        switch status {
        case .running:
            return Color.fromHex(customAccentHex, fallback: runningCyan)
        case .waitingForInput:
            return waitingAmber
        case .succeeded:
            return succeededEmerald
        case .failed:
            return failedCoral
        case .cancelled:
            return cancelledAmber
        }
    }

    static func color(for stepStatus: StepStatus, workflowAccent: Color) -> Color {
        switch stepStatus {
        case .pending:
            return idleSlate.opacity(0.42)
        case .running:
            return workflowAccent
        case .waitingForInput:
            return waitingAmber
        case .succeeded:
            return succeededEmerald
        case .failed:
            return failedCoral
        case .skipped:
            return cancelledAmber.opacity(0.75)
        }
    }
}

struct FocusedNeonTube: View {
    let color: Color
    let height: CGFloat

    var body: some View {
        ZStack {
            Capsule()
                .fill(color)
            Capsule()
                .fill(Color.white.opacity(0.14))
                .padding(.vertical, height * 0.3)
                .padding(.horizontal, 1.5)
        }
        .frame(height: height)
        .shadow(color: color.opacity(0.55), radius: 1.5)
        .shadow(color: color.opacity(0.28), radius: 3.2)
    }
}

struct AnimatedStatusLogo: View {
    let status: WorkflowStatus
    let iconName: String
    let neonColor: Color
    let size: CGFloat
    var enableNeon: Bool = true

    @State private var entranceScale: CGFloat = 1.0
    @State private var shakeOffset: CGFloat = 0

    var body: some View {
        ZStack {
            if enableNeon {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                neonColor.opacity(status == .running ? 0.16 : 0.13),
                                neonColor.opacity(0.0)
                            ],
                            center: .center,
                            startRadius: size * 0.15,
                            endRadius: size * 0.58
                        )
                    )
                    .frame(width: size * 1.12, height: size * 1.12)
            }

            switch status {
            case .running:
                HardwareSpinnerView(
                    color: neonColor,
                    lineWidth: max(1.6, size * 0.095),
                    size: size,
                    duration: 1.4,
                    isAnimating: true
                )
                .frame(width: size, height: size)

                Image(systemName: iconName)
                    .font(.system(size: size * 0.50, weight: .semibold))
                    .foregroundStyle(neonColor)
                    .shadow(color: enableNeon ? neonColor.opacity(0.42) : .clear, radius: enableNeon ? 2.5 : 0)

            case .waitingForInput:
                HardwareAttentionPulseView(
                    color: neonColor,
                    size: size * 1.15,
                    isAnimating: true
                )
                .frame(width: size * 1.15, height: size * 1.15)

                Image(systemName: "hand.raised.fill")
                    .font(.system(size: size * 0.56, weight: .bold))
                    .foregroundStyle(neonColor)
                    .shadow(color: enableNeon ? neonColor.opacity(0.55) : .clear, radius: enableNeon ? 3.2 : 0)

            case .succeeded:
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: size * 0.76, weight: .semibold))
                    .foregroundStyle(neonColor)
                    .shadow(color: enableNeon ? neonColor.opacity(0.42) : .clear, radius: enableNeon ? 2.8 : 0)
                    .scaleEffect(entranceScale)

            case .failed:
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: size * 0.7, weight: .semibold))
                    .foregroundStyle(neonColor)
                    .shadow(color: enableNeon ? neonColor.opacity(0.45) : .clear, radius: enableNeon ? 2.8 : 0)
                    .offset(x: shakeOffset)
                    .scaleEffect(entranceScale)

            case .cancelled:
                Image(systemName: "pause.circle.fill")
                    .font(.system(size: size * 0.74, weight: .semibold))
                    .foregroundStyle(neonColor)
                    .shadow(color: enableNeon ? neonColor.opacity(0.38) : .clear, radius: enableNeon ? 2.4 : 0)
                    .scaleEffect(entranceScale)
            }
        }
        .frame(width: size, height: size)
        .onChange(of: status) { _, newStatus in
            if newStatus.isTerminal {
                triggerTerminalEntrance(for: newStatus)
            }
        }
    }

    private func triggerTerminalEntrance(for newStatus: WorkflowStatus) {
        withAnimation(.spring(response: 0.22, dampingFraction: 0.6)) {
            entranceScale = 1.16
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(160))
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                entranceScale = 1.0
            }
        }

        guard newStatus == .failed else { return }
        Task { @MainActor in
            for offset in [-2.4, 2.4, -1.6, 1.6, 0.0] {
                withAnimation(.linear(duration: 0.055)) {
                    shakeOffset = offset
                }
                try? await Task.sleep(for: .milliseconds(55))
            }
        }
    }
}

struct AnimatedStepLogo: View {
    let status: StepStatus
    let accentColor: Color
    let size: CGFloat

    var body: some View {
        let neon = NeonPalette.color(for: status, workflowAccent: accentColor)

        ZStack {
            switch status {
            case .pending:
                Circle()
                    .fill(neon.opacity(0.36))
                    .frame(width: size * 0.4, height: size * 0.4)

            case .running:
                HardwareSpinnerView(
                    color: neon,
                    lineWidth: 1.9,
                    size: size * 0.92,
                    duration: 1.15,
                    isAnimating: true,
                    showCenterDot: true
                )
                .frame(width: size * 0.92, height: size * 0.92)

            case .waitingForInput:
                HardwareAttentionPulseView(
                    color: neon,
                    size: size * 1.05,
                    isAnimating: true
                )
                .frame(width: size * 1.05, height: size * 1.05)

                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: size * 0.86, weight: .bold))
                    .foregroundStyle(neon)
                    .shadow(color: neon.opacity(0.55), radius: 3.0)

            case .succeeded:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: size * 0.86, weight: .semibold))
                    .foregroundStyle(neon)
                    .shadow(color: neon.opacity(0.38), radius: 2.4)

            case .failed:
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: size * 0.86, weight: .semibold))
                    .foregroundStyle(neon)
                    .shadow(color: neon.opacity(0.42), radius: 2.6)

            case .skipped:
                Image(systemName: "forward.circle.fill")
                    .font(.system(size: size * 0.82, weight: .medium))
                    .foregroundStyle(neon)
                    .shadow(color: neon.opacity(0.3), radius: 2)
            }
        }
        .frame(width: size, height: size)
    }
}
