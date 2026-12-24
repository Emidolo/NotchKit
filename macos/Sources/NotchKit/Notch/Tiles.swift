import SwiftUI

/// One large target in the notch: a tool to open, or a setting to switch.
struct Tile: Identifiable {
    let title: String
    let icon: String
    /// Drawn instead of the icon when the value itself says more, such as a shortcut.
    var symbols: String? = nil
    /// White when on; nil for tiles that aren't switches.
    var on: Bool? = nil
    /// Its place in the order things were picked.
    var number: Int? = nil
    /// Opens another page instead of acting right here.
    var leads = false
    var enabled = true
    /// Said under the tiles while the cursor is on this one.
    var hint = ""
    let action: () -> Void

    var id: String { title }
}

/// Tiles in two rows that fill the notch, with room for one line underneath when there is something to say.
struct TileGrid: View {
    let tiles: [Tile]
    let scale: CGFloat
    /// nil leaves out the line under the tiles. Otherwise the hint of the tile under the cursor takes its place.
    var note: String? = nil
    var problem: String? = nil
    var oneRow = false
    @State private var hovered: String?

    /// Two rows, the first one longer when the number is odd.
    static func rows(_ count: Int) -> [Range<Int>] {
        let columns = (count + 1) / 2
        return [0..<columns, columns..<count].filter { !$0.isEmpty }
    }

    var body: some View {
        let rows = oneRow ? [0..<tiles.count] : Self.rows(tiles.count), columns = rows.first?.count ?? 0
        VStack(spacing: 8) {
            ForEach(rows, id: \.lowerBound) { row in
                HStack(spacing: 8) {
                    ForEach(tiles[row]) { tile in
                        TileView(tile: tile, scale: scale, hovering: hovered == tile.id)
                            .onHover { if $0 { hovered = tile.id } else if hovered == tile.id { hovered = nil } }
                    }
                    // A shorter row keeps its tiles the size of the others.
                    ForEach(row.count..<max(columns, row.count), id: \.self) { _ in Color.clear }
                }
            }
            if let note {
                let hint = tiles.first { $0.id == hovered }?.hint ?? ""
                Text(problem ?? (hint.isEmpty ? note : hint)).font(.system(size: 11.5 * scale))
                    .foregroundStyle(problem == nil ? .white.opacity(0.65) : .orange)
                    .lineLimit(1).minimumScaleFactor(0.8).frame(height: 14 * scale)
            }
        }
        .animation(.smooth(duration: 0.15), value: hovered)
    }
}

private struct TileView: View {
    let tile: Tile
    let scale: CGFloat
    let hovering: Bool

    var body: some View {
        let lit = tile.on == true
        Button(action: tile.action) {
            VStack(spacing: 4 * scale) {
                Group {
                    if let symbols = tile.symbols {
                        Text(symbols).font(.system(size: 15 * scale, weight: .semibold))
                    } else {
                        Image(systemName: tile.icon).font(.system(size: 17 * scale, weight: .medium))
                    }
                }
                .frame(height: 20 * scale)
                Text(tile.title).font(.system(size: 13 * scale, weight: .semibold))
            }
            .foregroundStyle(lit ? .black : .white)
            .lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topTrailing) {
                Group {
                    if let number = tile.number {
                        Text("\(number)").font(.system(size: 11 * scale, weight: .bold))
                    } else if tile.leads {
                        Image(systemName: "chevron.right").font(.system(size: 9 * scale, weight: .bold)).opacity(0.5)
                    }
                }
                .padding(.top, 7).padding(.trailing, 10)
            }
            // As one picture, or some symbols keep the color they had before the tile turned white.
            .compositingGroup()
            .tile(lit: lit, hovering: hovering && tile.enabled)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!tile.enabled)
        .opacity(tile.enabled ? 1 : 0.45)
        .animation(.smooth(duration: 0.15), value: lit)
        .accessibilityLabel(tile.title + (tile.symbols.map { ", " + $0 } ?? ""))
        .accessibilityValue(tile.on.map { $0 ? "On" : "Off" } ?? "")
        .accessibilityHint(tile.hint)
    }
}

extension View {
    /// The notch's large targets: smoked while idle, a little lighter under the cursor, white when chosen.
    func tile(lit: Bool, hovering: Bool = false) -> some View {
        foregroundStyle(lit ? .black : .white)
            .background(.white.opacity(lit ? 1 : hovering ? 0.24 : 0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Every tool that is switched on.
struct AllToolsView: View {
    let notch: NotchController

    var body: some View {
        let tools = WidgetStore.shared.visible
        if tools.isEmpty {
            EmptyHint(icon: "square.grid.2x2", title: "No tools switched on", detail: "Pick some in Settings → In your notch.")
        } else {
            TileGrid(tiles: tools.map { tool in Tile(title: tool.title, icon: tool.icon) { notch.show(tool) } }, scale: notch.homeScale)
        }
    }
}
