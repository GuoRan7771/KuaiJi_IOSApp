//
//  DuoEnvironment.swift
//  KuaiJi
//
//  iPhone Duo（折叠屏）的系统状态：在根视图读一次，往下用环境值传。
//

import SwiftUI

extension EnvironmentValues {
    /// 这台设备有转轴（iPhone Duo）。普通 iPhone、iPad 和 iOS 27.1 以前的系统上一直是 false。
    @Entry var isFoldable = false
    /// 系统此刻把工具栏、标签栏竖着放在屏幕哪一侧；nil 表示照常横着放（普通 iPhone、iPad、Duo 内屏竖拿）。
    /// 和硬件对齐：和别的 App 左右分屏、自己在左半边时是 `.leading`。
    @Entry var verticalBarEdge: HorizontalEdge?
}

extension View {
    /// 挂在根视图上，读取转轴和竖向栏的状态。
    func readsDuoEnvironment() -> some View {
        modifier(DuoEnvironmentReader())
    }

    /// 工具栏按钮的样子：Duo 的竖向栏只放得下图标，用「图标 + 名字」（名字在溢出菜单里显示）；其他设备照旧显示文字。
    func foldableToolbarLabel(systemImage: String) -> some View {
        modifier(FoldableToolbarLabel(systemImage: systemImage))
    }
}

private struct DuoEnvironmentReader: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.modifier(DuoEnvironmentObserver())
        } else {
            content
        }
    }
}

@available(iOS 27.1, *)
private struct DuoEnvironmentObserver: ViewModifier {
    @Environment(\.toolbarVerticalEdge) private var edge
    /// 见过转轴就一直算折叠屏：合上、分屏时不来回换导航结构。
    @State private var hasHinge = false

    func body(content: Content) -> some View {
        content
            .environment(\.isFoldable, hasHinge || edge != nil)
            .environment(\.verticalBarEdge, edge)
            .onHingeChange { _, context in
                if context.hinge != nil { hasHinge = true }
            }
    }
}

private struct FoldableToolbarLabel: ViewModifier {
    let systemImage: String
    @Environment(\.isFoldable) private var isFoldable

    func body(content: Content) -> some View {
        if isFoldable {
            Label { content } icon: { Image(systemName: systemImage) }
        } else {
            content
        }
    }
}

/// 列表的「编辑 / 完成」按钮。系统的 `EditButton` 是文字，在 Duo 上进不了侧边竖栏，会和同一页的其他按钮分开；
/// Duo 上换成图标（名字留给读屏和溢出菜单），其他设备照旧用系统的。
struct FoldableEditButton: View {
    @Environment(\.isFoldable) private var isFoldable
    @Environment(\.editMode) private var editMode

    var body: some View {
        if isFoldable {
            let isEditing = editMode?.wrappedValue.isEditing == true
            Button {
                withAnimation { editMode?.wrappedValue = isEditing ? .inactive : .active }
            } label: {
                Label(isEditing ? L.done.localized : L.edit.localized,
                      systemImage: isEditing ? "checkmark" : "pencil")
            }
        } else {
            EditButton()
        }
    }
}
