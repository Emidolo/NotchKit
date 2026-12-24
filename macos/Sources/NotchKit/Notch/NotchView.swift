import SwiftUI

struct NotchView: View {
    let notch: NotchController

    /// Light caught on the glass edge, fading out before the screen's own edge.
    private var rim: LinearGradient {
        LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: .white.opacity(0.28), location: 1)],
                       startPoint: .top, endPoint: .bottom)
    }

    /// The song's colors are behind every page, so going from one to another doesn't change the room you're in.
    private var glows: Bool {
        let store = WidgetStore.shared
        return !MusicModel.shared.title.isEmpty && (store.showsMusicOnHome || notch.current?.id == Widget.music.id)
    }

    var body: some View {
        // Reading the indicators here makes this view follow the widgets' progress.
        // ponytail: first indicator left of the notch, the rest share the right; widen the ears if that gets crowded.
        let indicators = WidgetStore.shared.visible.compactMap { $0.indicator?() }
        let ears = !indicators.isEmpty && !notch.overFullscreen && (notch.drawn || !notch.notch.isEmpty)
        let size = notch.expanded ? notch.expandedSize : notch.collapsedSize(ears: ears)
        let radius: CGFloat = notch.expanded ? 24 : min(10, min(size.width, size.height) / 2)
        // Corners round on the side facing into the screen.
        let edge = notch.edge
        let r = { (sides: [NotchGeometry.Edge]) in sides.contains(edge) ? 0 : radius }
        let alignment: Alignment = switch edge {
        case .top: .top
        case .bottom: .bottom
        case .left: .leading
        case .right: .trailing
        }
        let shape = UnevenRoundedRectangle(topLeadingRadius: r([.top, .left]), bottomLeadingRadius: r([.bottom, .left]),
                                           bottomTrailingRadius: r([.bottom, .right]), topTrailingRadius: r([.top, .right]), style: .continuous)
        ZStack(alignment: .top) {
            // Closed, it is as black as the camera notch it hides behind; open, it turns to glass.
            ZStack {
                if notch.expanded {
                    GlassBackground(strip: notch.edge == .top ? notch.stripHeight : 0, tinted: glows)
                }
                Color.black.opacity(notch.expanded ? 0 : 1)
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(rim, lineWidth: 1).opacity(notch.expanded ? 1 : 0) }
            if notch.expanded {
                ExpandedView(notch: notch)
                    .opacity(notch.drag == nil ? 1 : 0)
                    .overlay(alignment: .topLeading) {
                        if let drag = notch.drag { DropTiles(drag: drag, size: size, strip: notch.stripHeight) }
                    }
                    .transition(.opacity)
            } else if ears && notch.drawn {
                let stack = edge.isHorizontal ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
                stack { ForEach(indicators.indices, id: \.self) { indicators[$0] } }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if ears {
                HStack(spacing: 6) {
                    indicators[0]
                    Spacer(minLength: notch.notch.width)
                    ForEach(indicators.indices.dropFirst(), id: \.self) { indicators[$0] }
                }
                .padding(.horizontal, 11)
                .frame(height: notch.notch.height)
            }
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .onHover { notch.hover($0) }
        .onTapGesture { notch.expand() }
        .onDrop(of: [.fileURL], delegate: FileDropDelegate(notch: notch))
        .onChange(of: ears, initial: true) { notch.setEars($1) }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
    }
}

private struct ExpandedView: View {
    let notch: NotchController

    var body: some View {
        let current = notch.current
        VStack(spacing: 0) {
            // The way back sits left of the physical notch, the other tools and Settings right of it.
            HStack(spacing: 0) {
                HStack(spacing: 0) {
                    if let current {
                        Button { notch.show(nil) } label: {
                            Label(current.title, systemImage: "chevron.left").font(.system(size: 13, weight: .semibold))
                                .frame(height: 24).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Back to Home")
                        .accessibilityLabel("Back to Home, from \(current.title)")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: notch.notch.width)
                HStack(spacing: 10) {
                    Menu {
                        ForEach(WidgetStore.shared.visible) { widget in
                            Button { notch.show(widget) } label: { Label(widget.title, systemImage: widget.icon) }
                        }
                    } label: {
                        Image(systemName: "square.grid.2x2").frame(width: 18, height: 18).contentShape(Rectangle())
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .help("All tools").accessibilityLabel("All tools")
                    iconButton("gearshape", "Settings") { SettingsWindow.show() }
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(height: notch.stripHeight)
            .padding(.horizontal, 18)

            Group {
                if let current { current.view() } else { HomeView(notch: notch) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding([.horizontal, .bottom], 16)
            .padding(.top, 8)
        }
    }
}
