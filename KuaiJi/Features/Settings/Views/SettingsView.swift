//
//  SettingsView.swift
//  KuaiJi
//
//  Settings screen, data management, and related navigation.
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SettingsView<Model: SettingsViewModelProtocol>: View {
    @ObservedObject var viewModel: Model
    @ObservedObject var rootViewModel: AppRootViewModel
    @ObservedObject var personalSettingsViewModel: PersonalLedgerSettingsViewModel
    @ObservedObject var personalLedgerRoot: PersonalLedgerRootViewModel
    @EnvironmentObject var appState: AppState
    @AppStorage("theme") private var theme = "default"
    @State private var showingContactSheet = false
    @State private var showingClearDataAlert = false
    @State private var showingProfileEdit = false
    @State private var showingGuide = false
    @State private var showingImportPicker = false
    @State private var showingImportConfirmation = false
    @State private var pendingImportURL: URL?
    @State private var showingAlert = false
    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var showingPersonalClearAlert = false
    @State private var showingEraseAbsolutelyAllAlert = false
    @State private var quickActionSelection: QuickActionSelection = .none
    @State private var showingSharedCSVPicker = false
    @State private var showingSupport = false
    /// 两栏时（iPhone Duo）点开的页面交给外面，在右栏显示；nil 表示推进自己所在的导航栈。
    var route: Binding<SettingsRoute?>?
    @State private var pushedRoute: SettingsRoute?

    private func open(_ destination: SettingsRoute) {
        if let route {
            route.wrappedValue = destination
        } else {
            pushedRoute = destination
        }
    }

    private enum QuickActionSelection: Hashable, Identifiable {
        case none
        case shared(UUID)
        case personal

        var id: String {
            switch self {
            case .none: return "none"
            case .personal: return "personal"
            case .shared(let id): return id.uuidString
            }
        }
    }

    private func selection(from target: QuickActionTarget?) -> QuickActionSelection {
        switch target {
        case .shared(let id): return rootViewModel.ledgerSummaries.contains { $0.id == id } ? .shared(id) : .none
        case .personal: return .personal
        case .none: return .none
        }
    }

    private enum SharedCSVExportError: LocalizedError {
        case ledgerMissing

        var errorDescription: String? {
            switch self {
            case .ledgerMissing:
                return L.settingsExportSharedCSVNotFound.localized
            }
        }
    }

    private enum SettingsScrollTarget: Hashable {
        case dataManagement
    }
    var body: some View {
        ScrollViewReader { proxy in
            Form {
            Group {
            // 个人信息
            Section {
                if let currentUser = viewModel.getCurrentUser() {
                    Button {
                        showingProfileEdit = true
                    } label: {
                        HStack(spacing: 12) {
                            Text(currentUser.avatarEmoji ?? "👤")
                                .font(.largeTitle)
                                .frame(width: 50, height: 50)
                                .background(Circle().fill(Color.secondary.opacity(0.1)))
                            
                            VStack(alignment: .leading, spacing: 4) {
                                Text(currentUser.name)
                                    .font(.headline)
                                    .foregroundStyle(Color.appTextPrimary)
                                Text(L.profileUserIdLabel.localized(currentUser.userId))
                                    .appSecondaryTextStyle()
                                Text(L.profileCurrencyLabel.localized(currentUser.currency.rawValue))
                                    .appSecondaryTextStyle()
                            }
                            
                            Spacer()
                            
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(Color.appSecondaryText)
                        }
                        .padding(.vertical, 4)
                    }
                }
            } header: {
                Text(L.profileTitle.localized)
            } footer: {
                Text(L.profileViewInfo.localized)
                    .appSecondaryTextStyle()
            }
            
            Section(L.settingsInterfaceDisplay.localized) {
                Button {
                    openSystemSettings()
                } label: {
                    SettingsRowLabel(title: L.settingsLanguage.localized)
                }

                Picker(selection: $theme) {
                    Text(L.themeDefault.localized).tag("default")
                    Text(L.themeForest.localized).tag("forest")
                    Text(L.themePeach.localized).tag("peach")
                    Text(L.themeLavender.localized).tag("lavender")
                    Text(L.themeAlps.localized).tag("alps")
                    Text(L.themeMorandi.localized).tag("morandi")
                    Text(L.themeChristmas.localized).tag("christmas")
                } label: {
                    Text(L.settingsColorScheme.localized)
                        .foregroundStyle(Color.appLedgerContentText)
                }
                .tint(Color.appToggleOn)
                Toggle(L.settingsShowSharedLedger.localized, isOn: $appState.showSharedLedgerTab)
                    .tint(Color.appToggleOn)
                    .foregroundStyle(Color.appLedgerContentText)
                
                Toggle(L.settingsShowPersonalLedger.localized, isOn: $appState.showPersonalLedgerTab)
                    .tint(Color.appToggleOn)
                    .foregroundStyle(Color.appLedgerContentText)
                
                HStack {
                    Text(L.settingsSharedLanding.localized)
                        .foregroundStyle(Color.appLedgerContentText)
                    Spacer()
                    Picker(selection: Binding(get: {
                        switch appState.getSharedLandingPreference() {
                        case .list: return "list"
                        case .ledger(let id):
                            // 选过的账本已经删了：按「列表」显示
                            return rootViewModel.ledgerSummaries.contains { $0.id == id } ? id.uuidString : "list"
                        }
                    }, set: { (raw: String) in
                        if raw == "list" {
                            appState.setSharedLandingPreference(.list)
                        } else if let id = UUID(uuidString: raw) {
                            appState.setSharedLandingPreference(.ledger(id))
                        }
                    })) {
                        Text(L.settingsSharedLandingList.localized).tag("list")
                        ForEach(rootViewModel.ledgerSummaries, id: \.id) { ledger in
                            Text(ledger.name).tag(ledger.id.uuidString)
                        }
                    } label: { EmptyView() }
                    .pickerStyle(.menu)
                    .tint(Color.appToggleOn)
                    .accessibilityIdentifier("settings.sharedLandingPicker")
                }
            }
            
            // 快速记账默认账本设置
            Section {
                Picker(selection: $quickActionSelection) {
                    Text(L.settingsDefaultLedgerNone.localized)
                        .tag(QuickActionSelection.none)
                    Text(L.settingsQuickActionPersonal.localized)
                        .tag(QuickActionSelection.personal)
                    ForEach(rootViewModel.ledgerSummaries, id: \.id) { ledger in
                        Text(ledger.name)
                            .tag(QuickActionSelection.shared(ledger.id))
                    }
                } label: {
                    Text(L.settingsDefaultLedger.localized)
                        .foregroundStyle(Color.appLedgerContentText)
                }
                .onChangeCompat(of: quickActionSelection) {
                    switch quickActionSelection {
                    case .none:
                        appState.setQuickActionTarget(nil)
                    case .personal:
                        appState.setQuickActionTarget(.personal)
                    case .shared(let id):
                        appState.setQuickActionTarget(.shared(id))
                    }
                }
                .tint(Color.appToggleOn)
            } header: {
                Text(L.settingsQuickActionSection.localized)
            } footer: {
                Text(L.settingsDefaultLedgerDesc.localized)
                    .appSecondaryTextStyle()
            }
            
            // 个人账本设置
            Section {
                Toggle(L.personalFeeInclude.localized, isOn: $personalSettingsViewModel.countFeeInStats)
                    .tint(Color.appToggleOn)
                    .foregroundStyle(Color.appLedgerContentText)
                    .onChangeCompat(of: personalSettingsViewModel.countFeeInStats) {
                        Task { await personalSettingsViewModel.save() }
                    }
                Button {
                    open(.personalAccounts)
                } label: {
                    SettingsRowLabel(title: L.personalAccountsManage.localized)
                }
                Button {
                    open(.templates)
                } label: {
                    SettingsRowLabel(title: L.personalTemplatesTitle.localized)
                }
                Button {
                    open(.personalCategories)
                } label: {
                    SettingsRowLabel(title: L.personalCategoriesManage.localized)
                }
            } header: {
                Text(L.personalSettingsTitle.localized)
            }

            Section(L.settingsAbout.localized) {
                Button {
                    showingGuide = true
                } label: {
                    SettingsRowLabel(title: L.settingsGuide.localized)
                }
                Button {
                    open(.usageGuide)
                } label: {
                    SettingsRowLabel(title: L.settingsUsageGuide.localized)
                }

                Button {
                    showingSupport = true
                } label: {
                    SettingsRowLabel(title: L.settingsSupportMe.localized, systemImage: "heart.fill", iconColor: Color.appToggleOn)
                }

                Button {
                    AppReviewManager.requestInAppReview()
                } label: {
                    SettingsRowLabel(title: L.settingsRateApp.localized, systemImage: "star.fill", iconColor: Color.appToggleOn)
                }

                Button {
                    showingContactSheet = true
                } label: {
                    SettingsRowLabel(title: L.settingsContactMe.localized)
                }

                Button {
                    openPrivacySupport()
                } label: {
                    SettingsRowLabel(title: L.contactSupport.localized, systemImage: "arrow.up.right.square")
                }

                // 版本信息
                HStack {
                    Text(L.settingsVersion.localized)
                        .foregroundStyle(Color.appLedgerContentText)
                    Spacer()
                    Text(versionString())
                        .foregroundStyle(Color.appLedgerContentText)
                }
            }

            // 数据管理
            Section {
                Button {
                    exportData()
                } label: {
                    SettingsRowLabel(title: L.settingsExportData.localized, titleColor: Color.appTextPrimary, systemImage: "square.and.arrow.up")
                }

                Button {
                    showingImportPicker = true
                } label: {
                    SettingsRowLabel(title: L.settingsImportData.localized, titleColor: Color.appTextPrimary, systemImage: "square.and.arrow.down")
                }

                Button {
                    if rootViewModel.ledgerSummaries.isEmpty {
                        alertTitle = L.settingsExportSharedCSVEmptyTitle.localized
                        alertMessage = L.settingsExportSharedCSVEmptyMessage.localized
                        showingAlert = true
                    } else {
                        showingSharedCSVPicker = true
                    }
                } label: {
                    SettingsRowLabel(title: L.settingsExportSharedCSV.localized, titleColor: Color.appTextPrimary, systemImage: "square.and.arrow.up")
                }

                Button {
                    open(.personalCSVExport)
                } label: {
                    SettingsRowLabel(title: L.personalExportCSV.localized, titleColor: Color.appTextPrimary)
                }
            } header: {
                Text(L.settingsDataSection.localized)
            } footer: {
                Text(L.settingsExportDataDesc.localized)
                    .appSecondaryTextStyle()
            }
            .id(SettingsScrollTarget.dataManagement)
            .confirmationDialog(L.settingsExportSharedCSV.localized, isPresented: $showingSharedCSVPicker, titleVisibility: .visible) {
                ForEach(rootViewModel.ledgerSummaries, id: \.id) { ledger in
                    Button(ledger.name) {
                        exportSharedLedgerCSV(for: ledger)
                    }
                }
                Button(L.cancel.localized, role: .cancel) { }
            }

            Section {
                Button(role: .destructive) {
                    showingClearDataAlert = true
                } label: {
                    Text(L.settingsClearData.localized)
                        .frame(maxWidth: .infinity)
                }
            } footer: {
                Text(L.settingsClearDataWarning.localized)
                    .appSecondaryTextStyle()
            }

            Section {
                Button(role: .destructive) {
                    showingPersonalClearAlert = true
                } label: {
                    Text(L.personalClearData.localized)
                        .frame(maxWidth: .infinity)
                }
            } footer: {
                Text(L.personalClearHint.localized)
                    .appSecondaryTextStyle()
            }

            // 彻底抹除所有数据（共享+个人+设置）
            Section {
                Button(role: .destructive) {
                    showingEraseAbsolutelyAllAlert = true
                } label: {
                    Text(L.eraseAllData.localized)
                        .frame(maxWidth: .infinity)
                }
            } footer: {
                Text(L.eraseAllDataWarning.localized)
                    .appSecondaryTextStyle()
            }
            }
            .foldableSidebarRow()
        }
        .scrollContentBackground(.hidden)
        .background(Color.appBackground)
        .navigationDestination(item: $pushedRoute) { route in
            SettingsDestinationView(route: route, personalLedgerRoot: personalLedgerRoot)
        }
        .scrollDismissesKeyboard(.interactively)
        .dismissKeyboardOnTap()
        .navigationTitle(L.settingsTitle.localized)
        .onChangeCompat(of: appState.settingsDeepLink) {
            handleSettingsDeepLink(using: proxy)
        }
        .onAppear {
            // 初始化快速操作目标
            quickActionSelection = selection(from: appState.getQuickActionTarget())
            handleSettingsDeepLink(using: proxy)
        }
        .sheet(isPresented: $showingContactSheet) {
            ContactView()
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showingSupport) {
            SupportMeView()
                .presentationDetents([.fraction(0.67), .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showingProfileEdit) {
            if let currentUser = viewModel.getCurrentUser() {
                ProfileEditView(currentUser: currentUser) { name, emoji, currency in
                    guard viewModel.updateUserProfile(name: name, emoji: emoji, currency: currency) else { return false }
                    // 与启动时的同步一致：个人账本主币种跟随个人资料币种，立即生效
                    try? personalLedgerRoot.store.updatePreferences { prefs in
                        prefs.primaryDisplayCurrency = currency
                    }
                    personalSettingsViewModel.reloadFromStore()
                    return true
                }
            }
        }
        .errorAlert($personalSettingsViewModel.lastError)
        .scrollDismissesKeyboard(.interactively)
        .dismissKeyboardOnTap()
        .sheet(isPresented: $showingGuide) {
            WelcomeGuideView {
                showingGuide = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openPersonalTemplates)) { _ in
            open(.templates)
        }
        .alert(L.settingsConfirmDelete.localized, isPresented: $showingClearDataAlert) {
            Button(L.cancel.localized, role: .cancel) { }
            Button(L.delete.localized, role: .destructive) {
                viewModel.clearAllData()
                // 清除数据后，检查并重新显示首次设置界面
                appState.checkOnboardingStatus()
            }
        } message: {
            Text(L.settingsDeleteMessage.localized)
        }
        .alert(L.eraseAllConfirmTitle.localized, isPresented: $showingEraseAbsolutelyAllAlert) {
            Button(L.cancel.localized, role: .cancel) { }
            Button(L.delete.localized, role: .destructive) {
                viewModel.eraseAbsolutelyAll()
                // 个人账本数据已在数据库中删除，丢弃个人账本仍缓存的旧对象
                try? personalLedgerRoot.store.reloadAfterExternalChange()
            }
        } message: {
            Text(L.eraseAllConfirmMessage.localized)
        }
        .alert(L.settingsImportConfirmTitle.localized, isPresented: $showingImportConfirmation) {
            Button(L.cancel.localized, role: .cancel) {
                pendingImportURL = nil
            }
            Button(L.settingsImportConfirmButton.localized, role: .destructive) {
                performImport()
            }
        } message: {
            Text(L.settingsImportConfirmMessage.localized)
        }
        .alert(L.personalClearConfirmTitle.localized, isPresented: $showingPersonalClearAlert) {
            Button(L.cancel.localized, role: .cancel) { }
            Button(L.personalClearData.localized, role: .destructive) {
                clearPersonalData()
            }
        } message: {
            Text(L.personalClearConfirmMessage.localized)
        }
        .alert(alertTitle, isPresented: $showingAlert) {
            Button(L.ok.localized, role: .cancel) { }
        } message: {
            Text(alertMessage)
        }
        .fileImporter(isPresented: $showingImportPicker, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                pendingImportURL = url
                showingImportConfirmation = true
            case .failure(let error):
                alertTitle = L.settingsImportError.localized
                alertMessage = error.localizedDescription
                showingAlert = true
            }
        }
        }
    }
    
    private func handleSettingsDeepLink(using proxy: ScrollViewProxy) {
        guard let deepLink = appState.settingsDeepLink else { return }
        switch deepLink {
        case .dataManagement:
            withAnimation(.easeInOut) {
                proxy.scrollTo(SettingsScrollTarget.dataManagement, anchor: .top)
            }
        }
        appState.settingsDeepLink = nil
    }
    
    private func exportSharedLedgerCSV(for ledger: LedgerSummaryViewData) {
        do {
            let url = try makeSharedLedgerCSV(for: ledger)
            ShareSheet.present(url: url)
        } catch {
            alertTitle = L.settingsExportError.localized
            alertMessage = error.localizedDescription
            showingAlert = true
        }
    }

    private func makeSharedLedgerCSV(for ledger: LedgerSummaryViewData) throws -> URL {
        guard let info = rootViewModel.ledgerInfos[ledger.id] else {
            throw SharedCSVExportError.ledgerMissing
        }

        let header = [L.personalFieldDate, L.csvFieldTitle, L.personalFieldAmount, L.personalFieldCurrency,
                      L.personalFieldCategory, L.csvFieldPayer, L.csvFieldParticipants, L.personalFieldNote].map(\.localized)
        func name(_ id: UUID) -> String {
            rootViewModel.member(with: id)?.name ?? L.defaultUnknownMember.localized
        }
        let rows = info.expenses.sorted { $0.date > $1.date }.map { expense -> [String] in
            let totalMinor = expense.amountMinorUnits + expense.metadata.tipMinorUnits + expense.metadata.taxMinorUnits
            let amount = SettlementMath.decimal(fromMinorUnits: totalMinor, scale: 2)
            return [CSVFile.timestamp(expense.date),
                    CSVFile.userText(rootViewModel.resolvedTitle(for: expense)),
                    NSDecimalNumber(decimal: amount).stringValue,
                    info.currency.rawValue,
                    expense.category.displayName,
                    CSVFile.userText(name(expense.payerId)),
                    CSVFile.userText(expense.participants.map { name($0.userId) }.joined(separator: "; ")),
                    CSVFile.userText(expense.note)]
        }
        return try CSVFile.write(rows: [header] + rows, name: "\(ledger.name) \(CSVFile.day(Date()))")
    }

    private func clearPersonalData() {
        do {
            try personalLedgerRoot.store.clearAllPersonalData()
            alertTitle = L.personalClearSuccess.localized
            alertMessage = L.personalClearSuccessMessage.localized
            showingAlert = true
        } catch {
            alertTitle = L.personalClearFailed.localized
            alertMessage = error.localizedDescription
            showingAlert = true
        }
    }

    private func exportData() {
        let visibility = FeatureVisibilitySnapshot(showSharedAndFriends: appState.showSharedLedgerTab,
                                                   showPersonal: appState.showPersonalLedgerTab,
                                                   quickAction: appState.getQuickActionTarget())
        if let exportURL = viewModel.exportFullData(personalStore: personalLedgerRoot.store, visibility: visibility) {
            ShareSheet.present(url: exportURL)
        } else {
            alertTitle = L.settingsExportError.localized
            alertMessage = L.settingsExportErrorMessage.localized
            showingAlert = true
        }
    }
    
    private func performImport() {
        guard let url = pendingImportURL else { return }
        
        do {
            // 需要访问安全作用域资源
            let accessing = url.startAccessingSecurityScopedResource()
            defer {
                if accessing {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            
            let visibility = try viewModel.importFullData(from: url, personalStore: personalLedgerRoot.store)
            if let visibility {
                appState.showSharedLedgerTab = visibility.showSharedAndFriends
                appState.showPersonalLedgerTab = visibility.showPersonal
                appState.setQuickActionTarget(visibility.quickActionTarget())
                quickActionSelection = selection(from: appState.getQuickActionTarget())
            }
            personalSettingsViewModel.reloadFromStore()
            alertTitle = L.settingsImportSuccess.localized
            alertMessage = L.settingsImportSuccessMessage.localized
            showingAlert = true
            pendingImportURL = nil
        } catch {
            alertTitle = L.settingsImportError.localized
            alertMessage = error.localizedDescription + "\n\n" + L.settingsImportDataUnchanged.localized
            showingAlert = true
            pendingImportURL = nil
        }
    }
    
    private func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            if UIApplication.shared.canOpenURL(url) {
                UIApplication.shared.open(url)
            }
        }
    }
    
    private func openPrivacySupport() {
        if let url = URL(string: "https://guoran7771.github.io/KuaiJiPrivacy-Support/kuaji_privacy_support_trilingual.html") {
            UIApplication.shared.open(url)
        }
    }

    // Local helper for SettingsView scope
    private func versionString() -> String {
        let info = Bundle.main.infoDictionary
        let version = (info?["CFBundleShortVersionString"] as? String) ?? ""
        let build = (info?["CFBundleVersion"] as? String) ?? ""
        return build.isEmpty ? version : "\(version) (\(build))"
    }
}

/// 设置里可以点的一行：左边标题，右边图标。
private struct SettingsRowLabel: View {
    let title: String
    var titleColor = Color.appLedgerContentText
    var systemImage = "chevron.right"
    var iconColor = Color.appSecondaryText

    var body: some View {
        HStack {
            Text(title)
                .foregroundStyle(titleColor)
            Spacer()
            Image(systemName: systemImage)
                .font(.caption)
                .foregroundStyle(iconColor)
        }
    }
}
