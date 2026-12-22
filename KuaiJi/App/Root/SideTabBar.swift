//
//  SideTabBar.swift
//  KuaiJi
//
//  iPhone Duo 侧边的标签栏：点一下切换，也可以按住上下滑，旁边弹出名字。
//

import SwiftUI

/// iPhone Duo 竖向栏里的标签栏，代替系统的竖排标签栏（系统的只有图标，看不出各是什么）。
///
/// - 点一下切换；按住上下滑时选中的圆跟着手指走（略放大），滑过另一格轻震一下，松手停在最近的一格并切换。
/// - 按住超过 0.25 秒或者手指动了，圆的旁边（朝屏幕里面那一侧）弹出这一格的名字，跟着圆走；快点一下不弹，松手收起。
/// - 读屏时每一格是一个按钮，位置和看到的一致（换成分段控件的话，读到的位置会跑到屏幕外）。
struct SideTabBar<Tab: Hashable>: View {
    struct Item: Identifiable {
        let tab: Tab
        let title: String
        let symbol: String
        let selectedSymbol: String
        var id: Tab { tab }
    }

    let items: [Item]
    @Binding var selection: Tab
    /// 竖向栏在屏幕哪一侧；名字往另一侧弹。
    let edge: HorizontalEdge

    /// 按住时选中圆的中心（在这一列里的 y）；松手是 nil。
    @State private var dragY: CGFloat?
    @State private var showsName = false
    @State private var holdTimer: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 和系统竖向栏同宽。
    private let width: CGFloat = 48
    private let cell: CGFloat = 52

    private var height: CGFloat { CGFloat(items.count) * cell }
    private var selectedIndex: Int { items.firstIndex { $0.tab == selection } ?? 0 }
    /// 圆底下的那一格：按住时跟着手指，松手后是选中的。
    private var highlightedIndex: Int { dragY.map(nearestIndex) ?? selectedIndex }

    var body: some View {
        let y = dragY.map { min(max($0, cell / 2), height - cell / 2) } ?? center(of: selectedIndex)
        ZStack(alignment: .top) {
            Circle()
                .fill(Color.appTextPrimary.opacity(0.14))
                .frame(width: 44, height: 44)
                .scaleEffect(dragY == nil ? 1 : 1.12)
                .offset(y: y - 22)
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    Image(systemName: index == highlightedIndex ? item.selectedSymbol : item.symbol)
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(Color.appTextPrimary.opacity(index == highlightedIndex ? 1 : 0.55))
                        .frame(width: width, height: cell)
                        .contentShape(.accessibility, Rectangle())
                        .accessibilityElement()
                        .accessibilityLabel(item.title)
                        .accessibilityAddTraits(item.tab == selection ? [.isButton, .isSelected] : .isButton)
                        .accessibilityAction { selection = item.tab }
                }
            }
        }
        .frame(width: width, height: height)
        .contentShape(Rectangle())
        .gesture(drag)
        .sensoryFeedback(.selection, trigger: highlightedIndex)
        .modifier(SideBarGlass())
        .overlay(alignment: nameOnLeft ? .topLeading : .topTrailing) {
            // 和选中的圆同高放一个看不见的点，名字从这个点往屏幕里面伸
            Color.clear
                .frame(width: 1, height: 1)
                .overlay(alignment: nameOnLeft ? .trailing : .leading) {
                    if showsName { SideBarNameTag(title: items[highlightedIndex].title, onLeft: nameOnLeft) }
                }
                .offset(y: y)
        }
        // 竖向栏跟着硬件走，从右往左的语言里也不镜像
        .environment(\.layoutDirection, .leftToRight)
        .onDisappear {
            holdTimer?.cancel()
            dragY = nil
            showsName = false
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
        #if DEBUG
        .onAppear { if DemoData.showsTabName { showsName = true } }
        #endif
    }

    private var nameOnLeft: Bool { edge == .trailing }

    // MARK: - 手势

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if dragY == nil {
                    holdTimer?.cancel()
                    holdTimer = Task { @MainActor in
                        try? await Task.sleep(for: .seconds(0.25))
                        if !Task.isCancelled, dragY != nil { revealName(true) }
                    }
                }
                withAnimation(reduceMotion ? nil : .interactiveSpring(response: 0.22, dampingFraction: 0.86)) {
                    dragY = value.location.y
                }
                if abs(value.translation.height) > 6 { revealName(true) }
            }
            .onEnded { value in
                holdTimer?.cancel()
                let target = items[nearestIndex(value.location.y)].tab
                revealName(false)
                withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85)) {
                    dragY = nil
                    if target != selection { selection = target }
                }
            }
    }

    private func revealName(_ show: Bool) {
        guard showsName != show else { return }
        withAnimation(show ? .spring(response: 0.28, dampingFraction: 0.8) : .easeOut(duration: 0.18)) {
            showsName = show
        }
    }

    private func center(of index: Int) -> CGFloat { (CGFloat(index) + 0.5) * cell }

    private func nearestIndex(_ y: CGFloat) -> Int {
        min(max(Int((y / cell).rounded(.down)), 0), items.count - 1)
    }
}

struct SideBarGlass: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.glassEffect(.regular.interactive(), in: .capsule)
        } else {
            content.background(.regularMaterial, in: Capsule())
        }
    }
}

/// 按住竖条里的一格时，朝屏幕里面弹出的名字。
struct SideBarNameTag: View {
    let title: String
    let onLeft: Bool

    var body: some View {
        Text(title)
            .font(.system(size: 15, weight: .semibold, design: .rounded))
            .foregroundStyle(Color.appBackground)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 16)
            .frame(height: 36)
            .background(
                Capsule()
                    .fill(Color.appTextPrimary)
                    .shadow(color: .black.opacity(0.2), radius: 8, y: 2)
            )
            .contentTransition(.opacity)
            .padding(onLeft ? .trailing : .leading, 10)
            .fixedSize()
            .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: onLeft ? .trailing : .leading)))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
