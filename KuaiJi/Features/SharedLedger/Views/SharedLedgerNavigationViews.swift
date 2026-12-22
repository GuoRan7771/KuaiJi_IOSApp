//
//  SharedLedgerNavigationViews.swift
//  KuaiJi
//

import SwiftUI

struct LedgerNavigator: View {
    @ObservedObject var rootViewModel: AppRootViewModel
    @ObservedObject var listViewModel: LedgerListScreenModel
    @ObservedObject var friendViewModel: FriendListScreenModel
    @EnvironmentObject var appState: AppState
    @State private var showingCreateLedger = false
    @State private var showingShareLedger = false
    @State private var quickActionLedger: LedgerSummaryViewData?
    @State private var path = NavigationPath()
    @State private var hasLanded = false
    let onRequireLedgerTab: () -> Void

    @Environment(\.isFoldable) private var isFoldable
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// iPhone Duo 右栏里开着的那一页；nil 是没点开（收成一栏时就是账本列表）。
    @State private var route: Route?
    @State private var detailPath = NavigationPath()

    private enum Route: Hashable {
        case ledger(UUID)
        case friends
    }

    var body: some View {
        Group {
            if isFoldable {
                splitBody
            } else {
                stackBody
            }
        }
        .background(Color.appBackground)
    }

    private var stackBody: some View {
        NavigationStack(path: $path) {
            ledgerList(LedgerListView(viewModel: listViewModel)) {
                NavigationLink(destination: FriendListHost(viewModel: friendViewModel, rootViewModel: rootViewModel)) {
                    Label(L.tabFriends.localized, systemImage: "person.2")
                }
            }
            .navigationDestination(for: LedgerSummaryViewData.self) { summary in
                LedgerOverviewHost(rootViewModel: rootViewModel, summary: summary)
            }
        }
    }

    /// iPhone Duo：账本列表在左栏，账本、朋友在右栏打开；右栏没点开东西时显示最近更新的账本。
    private var splitBody: some View {
        FoldableSplitView(isShowingDetail: Binding(get: { route != nil }, set: { if !$0 { open(nil) } })) {
            ledgerList(LedgerListView(viewModel: listViewModel, selection: selectedLedger)
                .listStyle(.insetGrouped)) {
                Button { open(.friends) } label: {
                    Label(L.tabFriends.localized, systemImage: "person.2")
                }
            }
            #if DEBUG
            .onAppear { if DemoData.open == "friends" { open(.friends) } }
            #endif
        } detail: {
            NavigationStack(path: $detailPath) {
                FoldableDetailRoot(route: route, defaultRoute: defaultRoute) { route in
                    switch route {
                    case .friends:
                        FriendListHost(viewModel: friendViewModel, rootViewModel: rootViewModel)
                    case .ledger(let id):
                        if let summary = rootViewModel.ledgerSummaries.first(where: { $0.id == id }) {
                            LedgerOverviewHost(rootViewModel: rootViewModel, summary: summary)
                        }
                    }
                }
            }
        }
        .sideListActions([
            .init(title: L.syncShareLedger.localized, symbol: "antenna.radiowaves.left.and.right") { showingShareLedger = true },
            .init(title: L.tabFriends.localized, symbol: "person.2") { open(.friends) },
            .init(title: L.ledgersNew.localized, symbol: "plus") { showingCreateLedger = true }
        ], isActive: $usesSideActions)
        .onChange(of: rootViewModel.ledgerSummaries.map(\.id)) { _, ids in
            // 开着的账本被删掉了：回到列表
            if case .ledger(let id) = route, !ids.contains(id) { open(nil) }
        }
    }

    /// 左栏的按钮此刻在侧边竖条里，左栏顶上就不再放。
    @State private var usesSideActions = false
    private var isTwoColumn: Bool { isFoldable && sizeClass == .regular }

    private var defaultRoute: Route? {
        listViewModel.ledgers.first.map { .ledger($0.id) }
    }

    private var selectedLedger: Binding<UUID?> {
        Binding {
            // 两栏时右边显示的默认账本，在列表里也标成选中
            if case .ledger(let id) = route ?? (isTwoColumn ? defaultRoute : nil) { return id }
            return nil
        } set: { id in
            // 收成一栏返回列表时系统会清掉选中，由 `isShowingDetail` 处理；朋友页开着时不受影响
            if let id { open(.ledger(id)) }
        }
    }

    private func open(_ newRoute: Route?) {
        guard newRoute != route else { return }
        detailPath = NavigationPath()
        route = newRoute
    }

    private func ledgerList<Friends: View>(_ list: some View, @ViewBuilder friends: () -> Friends) -> some View {
        list
            .navigationTitle(L.ledgersPageTitle.localized)
            .toolbar {
                if !usesSideActions {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(action: { showingShareLedger = true }) {
                        Label(L.syncShareLedger.localized, systemImage: "antenna.radiowaves.left.and.right")
                    }
                    .tint(Color.appTextPrimary)
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    friends()
                        .tint(Color.appTextPrimary)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: { showingCreateLedger = true }) {
                        Label(L.ledgersNew.localized, systemImage: "plus")
                    }
                    .tint(Color.appTextPrimary)
                }
                }
            }
            .sheet(isPresented: $showingCreateLedger) {
                CreateLedgerSheet(viewModel: listViewModel)
            }
            .sheet(isPresented: $showingShareLedger) {
                NearbyDevicesHost(rootViewModel: rootViewModel)
            }
            .sheet(item: $quickActionLedger) { ledger in
                ExpenseFormHost(rootViewModel: rootViewModel, ledgerId: ledger.id)
            }
            .onChangeCompat(of: appState.quickActionTarget) {
                handleQuickAction()
            }
            .onAppear {
                // 只在第一次出现时跳到默认账本；从账本返回列表也会触发 onAppear，再跳就回不到列表了
                if !hasLanded {
                    activateSharedLandingIfNeeded()
                    hasLanded = !rootViewModel.ledgerSummaries.isEmpty
                }
                // 处理首次出现前已设置的 Quick Action 情况
                handleQuickAction()
            }
            .onChangeCompat(of: appState.sharedTabActivateAt) {
                activateSharedLandingIfNeeded()
            }
    }

    /// 直接打开某个账本（快捷记账、默认打开的账本）。
    private func show(_ summary: LedgerSummaryViewData) {
        if isFoldable { open(.ledger(summary.id)) }
        var newPath = NavigationPath()
        newPath.append(summary)
        path = newPath
    }

    private func handleQuickAction() {
        guard case .shared(let ledgerId) = appState.quickActionTarget else {
            return
        }

        guard let summary = rootViewModel.ledgerSummaries.first(where: { $0.id == ledgerId }) else {
            appState.quickActionTarget = nil
            return
        }

        appState.quickActionTarget = nil

        onRequireLedgerTab()
        show(summary)

        DispatchQueue.main.async {
            quickActionLedger = summary
        }
    }

    private func activateSharedLandingIfNeeded() {
        switch appState.getSharedLandingPreference() {
        case .list:
            break
        case .ledger(let ledgerId):
            guard let summary = rootViewModel.ledgerSummaries.first(where: { $0.id == ledgerId }) else {
                return
            }
            // 重置路径并跳转到指定账本
            show(summary)
        }
    }
}
