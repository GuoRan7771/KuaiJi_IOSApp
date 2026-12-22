//
//  FoldableSplitView.swift
//  KuaiJi
//
//  iPhone Duo 上每个标签页的骨架：系统的两栏导航。
//

import SwiftUI

/// iPhone Duo 用的两栏：左边是这个标签页的首页，右边是点开的内容。
///
/// - 内屏展开：两栏并排；半折时系统把两栏按折痕对半分，内容不会压在折痕上。
/// - 外屏（或分屏压窄）：收成一栏，和普通 iPhone 一样点进去、返回。
/// - `isShowingDetail` 决定收成一栏时停在哪一页，所以合上、展开时停在同一个地方。
struct FoldableSplitView<Sidebar: View, Detail: View>: View {
    @Binding var isShowingDetail: Bool
    @ViewBuilder var sidebar: Sidebar
    @ViewBuilder var detail: Detail

    @State private var visibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $visibility, preferredCompactColumn: compactColumn) {
            sidebar
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(min: 300, ideal: 380, max: 440)
        } detail: {
            detail
        }
        .navigationSplitViewStyle(.balanced)
        .background(Color.appBackground.ignoresSafeArea())
    }

    private var compactColumn: Binding<NavigationSplitViewColumn> {
        Binding {
            isShowingDetail ? .detail : .sidebar
        } set: { column in
            if column == .sidebar, isShowingDetail { isShowingDetail = false }
        }
    }
}

extension View {
    /// 两栏的左栏里系统会把分组卡片染成灰色；换回和右栏、普通 iPhone 一样的卡片颜色，选中的一行加深。
    /// 只在 iPhone Duo 上起作用。
    func foldableSidebarRow(isSelected: Bool = false) -> some View {
        modifier(FoldableSidebarRow(isSelected: isSelected))
    }
}

private struct FoldableSidebarRow: ViewModifier {
    let isSelected: Bool
    @Environment(\.isFoldable) private var isFoldable

    func body(content: Content) -> some View {
        content.listRowBackground(isFoldable ? background : nil)
    }

    private var background: some View {
        Color(uiColor: .secondarySystemGroupedBackground)
            .overlay(Color.appTextPrimary.opacity(isSelected ? 0.1 : 0))
    }
}

/// 右栏该显示哪一页：点开的那一页；没点开时宽屏显示默认页，
/// 窄屏保留刚才那一页（返回动画走完之前右栏还看得见，不能突然换成别的）。
struct FoldableDetailRoot<Route: Hashable, Content: View>: View {
    let route: Route?
    let defaultRoute: Route?
    @ViewBuilder let content: (Route) -> Content

    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var lastRoute: Route?

    var body: some View {
        ZStack {
            Color.appBackground.ignoresSafeArea()
            if let shown = route ?? (sizeClass == .compact ? lastRoute : defaultRoute) {
                content(shown).id(shown)
            }
        }
        .onChange(of: route, initial: true) { _, new in
            if let new { lastRoute = new }
        }
    }
}
