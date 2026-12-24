import SwiftUI

/// Every tool that is switched on, in two rows of tiles that fill the notch.
struct AllToolsView: View {
    let notch: NotchController

    /// Two rows, the first one longer when the number is odd.
    static func rows(_ count: Int) -> [Range<Int>] {
        let columns = (count + 1) / 2
        return [0..<columns, columns..<count].filter { !$0.isEmpty }
    }

    var body: some View {
        let tools = WidgetStore.shared.visible, rows = Self.rows(tools.count), columns = rows.first?.count ?? 0
        VStack(spacing: 8) {
            ForEach(rows, id: \.lowerBound) { row in
                HStack(spacing: 8) {
                    ForEach(tools[row]) { ToolTile(tool: $0, notch: notch) }
                    // A shorter row keeps its tiles the size of the others.
                    ForEach(row.count..<max(columns, row.count), id: \.self) { _ in Color.clear }
                }
            }
        }
        .overlay {
            if tools.isEmpty { EmptyHint(icon: "square.grid.2x2", title: "No tools switched on", detail: "Switch them on in Settings.") }
        }
    }
}

private struct ToolTile: View {
    let tool: Widget
    let notch: NotchController
    @State private var hovering = false

    var body: some View {
        let scale = notch.homeScale
        Button { notch.show(tool) } label: {
            VStack(spacing: 5 * scale) {
                Image(systemName: tool.icon).font(.system(size: 17 * scale, weight: .medium)).frame(height: 20 * scale)
                Text(tool.title).font(.system(size: 13 * scale, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .tile(lit: hovering)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.smooth(duration: 0.15), value: hovering)
    }
}

extension View {
    /// The notch's large targets: smoked while idle, white under the cursor.
    func tile(lit: Bool) -> some View {
        foregroundStyle(lit ? .black : .white)
            .background(.white.opacity(lit ? 1 : 0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
