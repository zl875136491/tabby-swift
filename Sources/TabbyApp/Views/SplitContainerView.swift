import SwiftUI
import TabbyCore
import TabbyTerminal

struct SplitContainerView: View {
    @ObservedObject var tabState: SplitTabState
    @ObservedObject var workspace: WorkspaceStore
    @ObservedObject var configService: ConfigService

    var body: some View {
        if let maxID = tabState.maximizedPaneID, let ctrl = tabState.panes[maxID] {
            TerminalPaneView(
                controller: ctrl,
                tabState: tabState,
                workspace: workspace,
                configService: configService,
                isFocused: true,
                showBorder: false
            )
        } else {
            renderNode(tabState.root)
        }
    }

    private func renderNode(_ node: SplitNode) -> AnyView {
        switch node {
        case .leaf(let paneID):
            if let ctrl = tabState.panes[paneID] {
                return AnyView(
                    TerminalPaneView(
                        controller: ctrl,
                        tabState: tabState,
                        workspace: workspace,
                        configService: configService,
                        isFocused: tabState.focusedPaneID == paneID,
                        showBorder: tabState.root.paneCount > 1
                    )
                )
            }
            return AnyView(Color.clear)

        case .split(let splitID, let orientation, let ratio, let first, let second):
            return AnyView(
                GeometryReader { geo in
                    let dividerSize: CGFloat = 4
                    if orientation == .horizontal {
                        let availableW = max(1, geo.size.width - dividerSize)
                        let w1 = availableW * CGFloat(ratio)
                        let w2 = availableW - w1
                        HStack(spacing: 0) {
                            renderNode(first)
                                .frame(width: w1, height: geo.size.height)
                            splitDivider(orientation: .horizontal, splitID: splitID, totalLength: availableW, currentRatio: ratio)
                            renderNode(second)
                                .frame(width: w2, height: geo.size.height)
                        }
                    } else {
                        let availableH = max(1, geo.size.height - dividerSize)
                        let h1 = availableH * CGFloat(ratio)
                        let h2 = availableH - h1
                        VStack(spacing: 0) {
                            renderNode(first)
                                .frame(width: geo.size.width, height: h1)
                            splitDivider(orientation: .vertical, splitID: splitID, totalLength: availableH, currentRatio: ratio)
                            renderNode(second)
                                .frame(width: geo.size.width, height: h2)
                        }
                    }
                }
            )
        }
    }

    private func splitDivider(orientation: SplitOrientation, splitID: UUID, totalLength: CGFloat, currentRatio: Double) -> some View {
        let scheme = configService.activeColorScheme
        return Rectangle()
            .fill(scheme.borderSubtle)
            .frame(
                width: orientation == .horizontal ? 4 : nil,
                height: orientation == .vertical ? 4 : nil
            )
            .contentShape(Rectangle())
            .onHover { hovering in
                if hovering {
                    if orientation == .horizontal {
                        NSCursor.resizeLeftRight.push()
                    } else {
                        NSCursor.resizeUpDown.push()
                    }
                } else {
                    NSCursor.pop()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        let delta = orientation == .horizontal ? value.translation.width : value.translation.height
                        let newRatio = currentRatio + Double(delta / max(1, totalLength))
                        tabState.root = tabState.root.updatingRatio(splitID: splitID, ratio: newRatio)
                    }
            )
    }
}
