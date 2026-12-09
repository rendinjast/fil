import SwiftUI

/// A round icon button, the same size as the tab bar is tall.
struct CircleIconButton: View {
    let systemImage: String
    let help: String
    var isEnabled = true
    /// Swaps the icon for a spinner, for a button whose action is in flight.
    var isLoading = false
    /// Colors the icon, for a button that doubles as a result indicator.
    var tint: Color? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: systemImage)
                        .font(.system(size: 13, weight: .medium))
                }
            }
            .frame(width: PopoverMetrics.tabBarHeight, height: PopoverMetrics.tabBarHeight)
            .background(Circle().fill(Color.primary.opacity(0.1)))
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isEnabled ? (tint ?? Color.primary) : Color.secondary)
        .opacity(isEnabled ? 1 : 0.4)
        .disabled(!isEnabled || isLoading)
        .help(help)
        .accessibilityLabel(help)
    }
}
