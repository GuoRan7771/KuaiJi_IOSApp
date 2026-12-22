//
//  ContentView.swift
//  KuaiJi
//
//  Main tab shell and shared ledger navigation views.
//

import SwiftUI
import UIKit
import SwiftData

struct ContentView: View {
    @ObservedObject var viewModel: AppRootViewModel
    @ObservedObject var personalLedgerRoot: PersonalLedgerRootViewModel
    @StateObject private var listViewModel: LedgerListScreenModel
    @StateObject private var friendViewModel: FriendListScreenModel
    @StateObject private var settingsViewModel: SettingsScreenModel
    @EnvironmentObject var appState: AppState
    @AppStorage("theme") private var theme = "default"

    @Environment(\.verticalBarEdge) private var verticalBarEdge

    private enum RootTab: Hashable { case personal, ledgers, settings }
    @State private var selectedTab: RootTab = .personal
    private enum HiddenTabEntry: Identifiable {
        case personal
        case shared(UUID)

        var id: String {
            switch self {
            case .personal: return "personal"
            case .shared(let id): return id.uuidString
            }
        }
    }
    @State private var hiddenTabEntry: HiddenTabEntry?

    init(viewModel: AppRootViewModel, personalLedgerRoot: PersonalLedgerRootViewModel) {
        self.viewModel = viewModel
        self.personalLedgerRoot = personalLedgerRoot
        _listViewModel = StateObject(wrappedValue: viewModel.makeLedgerListViewModel())
        _friendViewModel = StateObject(wrappedValue: viewModel.makeFriendListViewModel())
        _settingsViewModel = StateObject(wrappedValue: viewModel.makeSettingsViewModel())
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            if appState.showPersonalLedgerTab {
                PersonalLedgerNavigator(root: personalLedgerRoot)
                    .environmentObject(viewModel)
                    .toolbar(systemTabBarVisibility, for: .tabBar)
                    .tabItem { Label(L.tabPersonalLedger.localized, systemImage: "wallet.pass") }
                    .tag(RootTab.personal)
            }

            if appState.showSharedLedgerTab {
                LedgerNavigator(rootViewModel: viewModel,
                                listViewModel: listViewModel,
                                friendViewModel: friendViewModel,
                                onRequireLedgerTab: { selectedTab = .ledgers })
                    .toolbar(systemTabBarVisibility, for: .tabBar)
                    .tabItem { Label(L.tabLedgers.localized, systemImage: "list.bullet") }
                    .tag(RootTab.ledgers)
            }

            SettingsNavigator(viewModel: settingsViewModel, rootViewModel: viewModel, personalLedgerRoot: personalLedgerRoot)
                .toolbar(systemTabBarVisibility, for: .tabBar)
                .tabItem { Label(L.tabSettings.localized, systemImage: "gearshape") }
                .tag(RootTab.settings)
        }
        .overlay { sideTabBar }
        .id(theme) // Force full rebuild when theme changes to update all colors
        .onChangeCompat(of: appState.showPersonalLedgerTab) { ensureValidSelectedTab() }
        .onChangeCompat(of: appState.showSharedLedgerTab) { ensureValidSelectedTab() }
        // initial：冷启动时目标可能在这一页建好之前就设好了
        .onChange(of: appState.quickActionTarget, initial: true) { _, target in
            // 使用变化时的新值：各页面的处理器会在处理后把 quickActionTarget 置空，执行顺序不确定
            handleGlobalQuickAction(target)
        }
        .onChangeCompat(of: appState.settingsDeepLink) {
            handleSettingsDeepLinkTabSwitch()
        }
        .onReceive(NotificationCenter.default.publisher(for: .openPersonalTemplates)) { _ in
            selectedTab = .settings
        }
        .onChangeCompat(of: selectedTab) {
            if selectedTab == .ledgers {
                appState.requestSharedTabLandingActivation()
            }
        }
        // 要记账的那个标签页被隐藏时，直接在这里弹出表单
        .sheet(item: $hiddenTabEntry) { entry in
            switch entry {
            case .personal:
                PersonalRecordFormHost(root: personalLedgerRoot, existing: nil) { hiddenTabEntry = nil }
                    .environmentObject(viewModel)
            case .shared(let id):
                ExpenseFormHost(rootViewModel: viewModel, ledgerId: id)
            }
        }
        .onAppear {
            ensureValidSelectedTab()
            handleSettingsDeepLinkTabSwitch()
            #if DEBUG
            switch DemoData.tab {
            case "ledgers": selectedTab = .ledgers
            case "settings": selectedTab = .settings
            default: break
            }
            #endif
        }
        .tint(Color.appTextPrimary)
        .background(Color.appBackground.ignoresSafeArea())
    }
    
    // MARK: - iPhone Duo 侧边标签栏

    /// Duo 上工具栏竖着放在侧边时，系统的竖排标签栏换成 `SideTabBar`；其他情况都用系统的。
    private var systemTabBarVisibility: Visibility {
        verticalBarEdge == nil ? .automatic : .hidden
    }

    @ViewBuilder
    private var sideTabBar: some View {
        if let edge = verticalBarEdge {
            Color.clear
                .overlay(alignment: edge == .trailing ? .bottomTrailing : .bottomLeading) {
                    SideTabBar(items: sideTabItems, selection: $selectedTab, edge: edge)
                        // 和系统竖向栏对齐：离屏幕侧边 24、离底 34
                        .padding(edge == .trailing ? .trailing : .leading, 24)
                        .padding(.bottom, 34)
                }
                .environment(\.layoutDirection, .leftToRight)
                .ignoresSafeArea()
        }
    }

    private var sideTabItems: [SideTabBar<RootTab>.Item] {
        var items: [SideTabBar<RootTab>.Item] = []
        if appState.showPersonalLedgerTab {
            items.append(.init(tab: .personal, title: L.tabPersonalLedger.localized,
                               symbol: "wallet.pass", selectedSymbol: "wallet.pass.fill"))
        }
        if appState.showSharedLedgerTab {
            items.append(.init(tab: .ledgers, title: L.tabLedgers.localized,
                               symbol: "list.bullet", selectedSymbol: "list.bullet"))
        }
        items.append(.init(tab: .settings, title: L.tabSettings.localized,
                           symbol: "gearshape", selectedSymbol: "gearshape.fill"))
        return items
    }

    private func ensureValidSelectedTab() {
        // 如果当前选中的 tab 已被隐藏，切换到第一个可见 tab
        switch selectedTab {
        case .personal:
            if !appState.showPersonalLedgerTab {
                selectedTab = appState.showSharedLedgerTab ? .ledgers : .settings
            }
        case .ledgers:
            if !appState.showSharedLedgerTab {
                selectedTab = appState.showPersonalLedgerTab ? .personal : .settings
            }
        case .settings:
            // 永远可用，无需处理
            break
        }
    }

    private func handleGlobalQuickAction(_ target: QuickActionTarget?) {
        switch target {
        case .shared(let id):
            if appState.showSharedLedgerTab {
                selectedTab = .ledgers
            } else {
                appState.quickActionTarget = nil
                hiddenTabEntry = .shared(id)
            }
        case .personal:
            // 个人账本的记账表单挂在个人账本页上，需要切换过去才能显示
            if appState.showPersonalLedgerTab {
                selectedTab = .personal
            } else {
                appState.quickActionTarget = nil
                hiddenTabEntry = .personal
            }
        case .none:
            break
        }
    }

    private func handleSettingsDeepLinkTabSwitch() {
        if appState.settingsDeepLink != nil {
            selectedTab = .settings
        }
    }
}

#Preview {
    let schema = Schema(AppSchema.allModels)
    let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
    do {
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let personalRoot = PersonalLedgerRootViewModel(modelContext: container.mainContext, defaultCurrency: .cny)
        return ContentView(viewModel: AppRootViewModel(), personalLedgerRoot: personalRoot)
            .modelContainer(container)
    } catch {
        let fallbackConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        if let container = try? ModelContainer(for: schema, configurations: [fallbackConfig]) {
            let personalRoot = PersonalLedgerRootViewModel(modelContext: container.mainContext, defaultCurrency: .cny)
            return ContentView(viewModel: AppRootViewModel(), personalLedgerRoot: personalRoot)
                .modelContainer(container)
        }
        return Text("Preview init failed: \(error.localizedDescription)")
    }
}
