import AppKit
import SwiftUI

/// Files being held over the notch, and what they could become.
struct FileDrag {
    let urls: [URL]
    let formats: [Format]
    /// The format under the cursor.
    var target: Format?

    @MainActor init(_ urls: [URL]) {
        self.urls = urls.filter { Kind($0) != nil }
        formats = Conversion.quickFormats(self.urls) { Tool.find($0) != nil }
    }

    var title: String {
        if urls.isEmpty { return "NotchKit can't convert this" }
        let what = urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) files"
        return formats.isEmpty ? "Open \(what) in Converter" : "Turn \(what) into"
    }

    func label(_ format: Format) -> String {
        switch format {
        case .webp: "WebP"
        case .pdf where urls.count > 1: "One PDF"
        default: format.rawValue.uppercased()
        }
    }
}

/// One drop target for the whole notch. A target per tile would report leaving the notch every time the cursor
/// crossed from one to the next.
struct FileDropDelegate: DropDelegate {
    let notch: NotchController

    func dropEntered(info: DropInfo) { notch.dragEntered(Self.draggedFiles) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let target = format(at: info.location)
        // The cursor reports many times a second; only a change should redraw.
        if notch.drag?.target != target { notch.drag?.target = target }
        return DropProposal(operation: .copy)
    }

    func dropExited(info: DropInfo) { notch.dragExited() }
    func performDrop(info: DropInfo) -> Bool { notch.drop(on: format(at: info.location)) }

    private func format(at point: CGPoint) -> Format? {
        guard notch.expanded, let formats = notch.drag?.formats else { return nil }
        return NotchGeometry.dropTiles(formats.count, in: notch.expandedSize, strip: notch.stripHeight)
            .firstIndex { $0.contains(point) }.map { formats[$0] }
    }

    /// SwiftUI only hands over the files once they are dropped; the pasteboard names them while they are still held.
    private static var draggedFiles: [URL] {
        NSPasteboard(name: .drag).readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }
}

/// What the open notch shows while files are held over it: one large tile per format.
struct DropTiles: View {
    let drag: FileDrag
    let size: CGSize
    let strip: CGFloat

    var body: some View {
        let tiles = NotchGeometry.dropTiles(drag.formats.count, in: size, strip: strip)
        ZStack(alignment: .topLeading) {
            Text(drag.title).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, 24)
                .frame(width: size.width, height: tiles.isEmpty ? size.height - strip : NotchGeometry.dropTitleHeight)
                .offset(y: strip)
            ForEach(Array(zip(drag.formats, tiles)), id: \.0) { format, tile in
                let targeted = drag.target == format
                Text(drag.label(format)).font(.system(size: 20, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(targeted ? .black : .white)
                    .frame(width: tile.width, height: tile.height)
                    .background(.white.opacity(targeted ? 1 : 0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .offset(x: tile.minX, y: tile.minY)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .animation(.smooth(duration: 0.15), value: drag.target)
        .sensoryFeedback(.alignment, trigger: drag.target) { $1 != nil }
    }
}
