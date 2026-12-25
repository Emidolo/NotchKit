import SwiftUI

struct NotchView: View {
    let notch: NotchController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Light caught on the glass edge, fading out before the screen's own edge.
    private var rim: LinearGradient {
        LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: .white.opacity(0.28), location: 1)],
                       startPoint: .top, endPoint: .bottom)
    }

    /// The song's colors are behind every page, so going from one to another doesn't change the room you're in.
    private var glows: Bool {
        let store = WidgetStore.shared
        return !MusicModel.shared.title.isEmpty && ((store.showsMusicOnHome && !store.schoolMode) || notch.current?.id == Widget.music.id)
    }

    var body: some View {
        // Reading the indicators here makes this view follow the widgets' progress.
        // ponytail: first indicator left of the notch, the rest share the right; widen the ears if that gets crowded.
        // Over a fullscreen app only the open microphone shows.
        let shown = !notch.overFullscreen ? WidgetStore.shared.all : DictationModel.shared.recording ? [.dictation] : []
        let indicators = shown.compactMap { $0.indicator?() }
        let ears = !indicators.isEmpty && (notch.drawn || !notch.notch.isEmpty)
        let closed = notch.closedSize(ears: ears), edge = notch.edge, open = notch.expanded
        let size = open ? notch.expandedSize : notch.touched ? swollen(closed) : closed
        let alignment: Alignment = switch edge {
        case .top: .top
        case .bottom: .bottom
        case .left: .leading
        case .right: .trailing
        }
        let shape = NotchShape(edge: edge, radius: open ? 24 : notch.notice == nil ? 10 : 18,
                               shoulder: open ? NotchMotion.shoulder : notch.notice == nil ? 0 : NotchMotion.noticeShoulder)
        let ends: Edge.Set = edge.isHorizontal ? .horizontal : .vertical
        let along = reduceMotion ? nil : notch.motion.along, depth = reduceMotion ? nil : notch.motion.depth
        // Each side moves on its own spring; what is inside keeps its final size and is uncovered.
        Color.clear
            .modifier(Side(axis: .horizontal, length: size.width)).animation(edge.isHorizontal ? along : depth, value: size.width)
            .modifier(Side(axis: .vertical, length: size.height)).animation(edge.isHorizontal ? depth : along, value: size.height)
            .overlay {
                // Closed, it is as black as the camera notch it hides behind; open, it turns to glass.
                ZStack {
                    if notch.hasGlass {
                        GlassBackground(strip: edge == .top ? notch.stripHeight : 0, tinted: glows).transition(.identity)
                    }
                    Color.black.animation(reduceMotion ? .easeOut(duration: 0.2) : notch.motion.glass) { $0.opacity(open ? 0 : 1) }
                }
                .padding(ends, -NotchMotion.shoulder)
            }
            .overlay(alignment: alignment) { inside(indicators: indicators, ears: ears, closed: closed) }
            .padding(ends, NotchMotion.shoulder)
            .animation(along) {
                $0.overlay { shape.stroke(rim, lineWidth: 2).opacity(open ? 1 : 0) }.clipShape(shape)
            }
            .padding(ends, -NotchMotion.shoulder)
            // Where the notch is headed, not where the spring has got to, is what the cursor and drops land on.
            .frame(width: size.width, height: size.height, alignment: alignment)
            .contentShape(Rectangle())
            .onHover { notch.hover($0) }
            .onTapGesture { notch.expand() }
            .onDrop(of: [.fileURL], delegate: FileDropDelegate(notch: notch))
            .onChange(of: ears, initial: true) { notch.setEars($1) }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            .ignoresSafeArea()
            .preferredColorScheme(.dark)
    }

    private func swollen(_ size: CGSize) -> CGSize {
        let ends = 2 * NotchMotion.swelling.width, depth = NotchMotion.swelling.height
        return notch.edge.isHorizontal ? CGSize(width: size.width + ends, height: size.height + depth)
            : CGSize(width: size.width + depth, height: size.height + ends)
    }

    @ViewBuilder private func inside(indicators: [AnyView], ears: Bool, closed: CGSize) -> some View {
        if notch.expanded {
            let size = notch.expandedSize
            ExpandedView(notch: notch)
                .opacity(notch.drag == nil ? 1 : 0)
                .overlay(alignment: .topLeading) {
                    if let drag = notch.drag { DropTiles(drag: drag, size: size, strip: notch.stripHeight).focuses(0, in: notch) }
                }
                .frame(width: size.width, height: size.height)
                .transition(.asymmetric(insertion: .identity, removal: .opacity))
        } else if let notice = notch.notice {
            NoticeView(notice: notice)
                .frame(width: closed.width, height: closed.height, alignment: .bottom)
                .transition(.asymmetric(insertion: .opacity.animation(.smooth(duration: 0.25).delay(0.12)), removal: .opacity))
        } else if ears && notch.drawn {
            let stack = notch.edge.isHorizontal ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
            stack { ForEach(indicators.indices, id: \.self) { indicators[$0] } }
                .frame(width: closed.width, height: closed.height)
        } else if ears {
            HStack(spacing: 6) {
                indicators[0]
                Spacer(minLength: notch.notch.width)
                ForEach(indicators.indices.dropFirst(), id: \.self) { indicators[$0] }
            }
            .padding(.horizontal, 11)
            .frame(width: closed.width, height: closed.height)
        }
    }
}

private struct ExpandedView: View {
    let notch: NotchController

    var body: some View {
        let current = notch.current, page = notch.settingsPage
        let title = current?.title ?? page?.title ?? (notch.showsAllTools ? "All tools" : nil)
        let parent = page?.parent
        VStack(spacing: 0) {
            // The way back sits left of the physical notch, the other tools and Settings right of it.
            HStack(spacing: 0) {
                HStack(spacing: 0) {
                    if let title {
                        Button {
                            if let parent { notch.show(parent) } else { notch.show(nil) }
                        } label: {
                            Label(title, systemImage: "chevron.left").font(.system(size: 13, weight: .semibold))
                                .frame(height: 24).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Back to \(parent?.title ?? "Home")")
                        .accessibilityLabel("Back to \(parent?.title ?? "Home"), from \(title)")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: notch.notch.width)
                HStack(spacing: 10) {
                    let school = WidgetStore.shared.schoolMode
                    iconButton(school ? "graduationcap.fill" : "graduationcap", school ? "Leave school mode" : "School mode: only the tools for studying") {
                        WidgetStore.shared.schoolMode.toggle()
                        notch.show(nil)
                    }
                    .foregroundStyle(school ? .white : .secondary)
                    iconButton(notch.showsAllTools ? "square.grid.2x2.fill" : "square.grid.2x2", "All tools") {
                        if notch.showsAllTools { notch.show(nil) } else { notch.showAllTools() }
                    }
                    iconButton(page == nil ? "gearshape" : "gearshape.fill", "Settings") {
                        if page == nil { notch.show(SettingsPage.main) } else { notch.show(nil) }
                    }
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(height: notch.stripHeight)
            .padding(.horizontal, 18)
            .focuses(0, in: notch)

            Group {
                // No blur here: the tools have AppKit controls in them.
                if let current { current.view().focuses(1, in: notch, blurred: false) } else if let page {
                    SettingsView(page: page, notch: notch)
                } else if notch.showsAllTools {
                    AllToolsView(notch: notch)
                } else {
                    HomeView(notch: notch)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding([.horizontal, .bottom], 16)
            .padding(.top, 8)
        }
    }
}
