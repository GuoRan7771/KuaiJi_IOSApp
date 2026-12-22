//
//  SideActionBar.swift
//  KuaiJi
//
//  iPhone Duo 内屏横放时，左栏的按钮：放在侧边竖条的中段。
//

import SwiftUI

struct SideAction {
    let title: String
    let symbol: String
    let perform: () -> Void
}

extension View {
    /// 侧边竖条从上到下：右栏页面的按钮（系统放的）、左栏的按钮（这里放的）、标签栏。
    ///
    /// 只在两栏、系统的栏竖着放、而且够高时出现；`isActive` 告诉左栏自己的工具栏要不要让出来。
    func sideListActions(_ actions: [SideAction], isActive: Binding<Bool>) -> some View {
        modifier(SideListActions(actions: actions, isActive: isActive))
    }
}

private struct SideListActions: ViewModifier {
    let actions: [SideAction]
    @Binding var isActive: Bool

    @Environment(\.verticalBarEdge) private var edge
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var isTallEnough = true

    private var shows: Bool { edge != nil && sizeClass == .regular && isTallEnough }

    func body(content: Content) -> some View {
        content
            // 上面最多三个系统按钮、中段三个、标签栏三个，要整屏的高度才放得下；
            // 屏幕被画中画等占去一截时退回左栏顶上，免得叠在一起
            .onGeometryChange(for: Bool.self) { proxy in
                proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom >= 650
            } action: { isTallEnough = $0 }
            .overlay {
                if shows, let edge {
                    Color.clear
                        .overlay(alignment: edge == .trailing ? .bottomTrailing : .bottomLeading) {
                            SideActionBar(actions: actions, edge: edge)
                                .padding(edge == .trailing ? .trailing : .leading, 24)
                                // 标签栏离底 34、高 156，再空 16
                                .padding(.bottom, 206)
                        }
                        .environment(\.layoutDirection, .leftToRight)
                        .ignoresSafeArea()
                }
            }
            .onChange(of: shows, initial: true) { _, new in isActive = new }
    }
}

/// 一组竖排的按钮，手感和 `SideTabBar` 一样：点一下执行；按住弹出名字，可以滑到另一个再松手，滑出竖条松手就取消。
private struct SideActionBar: View {
    let actions: [SideAction]
    let edge: HorizontalEdge

    @State private var pressed: Int?
    @State private var showsName = false
    @State private var holdTimer: Task<Void, Never>?

    private let width: CGFloat = 48
    private let cell: CGFloat = 52
    private var nameOnLeft: Bool { edge == .trailing }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(actions.enumerated()), id: \.offset) { index, action in
                Image(systemName: action.symbol)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(Color.appTextPrimary)
                    .frame(width: width, height: cell)
                    .background {
                        Circle()
                            .fill(Color.appTextPrimary.opacity(pressed == index ? 0.14 : 0))
                            .frame(width: 44, height: 44)
                    }
                    .overlay(alignment: nameOnLeft ? .leading : .trailing) {
                        Color.clear
                            .frame(width: 1, height: 1)
                            .overlay(alignment: nameOnLeft ? .trailing : .leading) {
                                if showsName, pressed == index { SideBarNameTag(title: action.title, onLeft: nameOnLeft) }
                            }
                    }
                    .contentShape(.accessibility, Rectangle())
                    .accessibilityElement()
                    .accessibilityLabel(action.title)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { action.perform() }
            }
        }
        .contentShape(Rectangle())
        .gesture(press)
        .sensoryFeedback(.selection, trigger: pressed) { _, new in new != nil && showsName }
        .modifier(SideBarGlass())
        .onDisappear { release() }
    }

    private var press: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if holdTimer == nil {
                    holdTimer = Task { @MainActor in
                        try? await Task.sleep(for: .seconds(0.25))
                        if !Task.isCancelled { withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) { showsName = true } }
                    }
                }
                let target = index(at: value.location)
                if target != pressed { withAnimation(.easeOut(duration: 0.12)) { pressed = target } }
            }
            .onEnded { value in
                let target = index(at: value.location)
                withAnimation(.easeOut(duration: 0.18)) { release() }
                if let target { actions[target].perform() }
            }
    }

    private func release() {
        holdTimer?.cancel()
        holdTimer = nil
        pressed = nil
        showsName = false
    }

    private func index(at point: CGPoint) -> Int? {
        guard point.x > -24, point.x < width + 24, point.y >= 0 else { return nil }
        let index = Int(point.y / cell)
        return actions.indices.contains(index) ? index : nil
    }
}
