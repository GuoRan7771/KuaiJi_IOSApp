//
//  SharedLedgerListViews.swift
//  KuaiJi
//

import SwiftUI

struct FriendListHost: View {
    @ObservedObject var viewModel: FriendListScreenModel
    @ObservedObject var rootViewModel: AppRootViewModel
    @State private var showingAddFriend = false
    @State private var showingMyQRCode = false
    @State private var showingScanner = false
    @State private var showingDuplicateAlert = false
    /// 扫码页还开着时弹不出提示，先记下来，等它收起后再弹。
    @State private var duplicateMessage: String?

    var body: some View {
        FriendListView(viewModel: viewModel)
            .navigationTitle(L.friendsTitle.localized)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button {
                            showingAddFriend = true
                        } label: {
                            Label(L.friendMenuManualInput.localized, systemImage: "keyboard")
                        }

                        Button {
                            showingMyQRCode = true
                        } label: {
                            Label(L.friendMenuMyQRCode.localized, systemImage: "qrcode")
                        }

                        Button {
                            showingScanner = true
                        } label: {
                            Label(L.friendMenuScanQRCode.localized, systemImage: "qrcode.viewfinder")
                        }
                    } label: {
                        Label(L.friendsAdd.localized, systemImage: "plus")
                    }
                    .tint(Color.appTextPrimary)
                }
            }
            .sheet(isPresented: $showingAddFriend) {
                AddFriendSheet(viewModel: viewModel, defaultCurrency: rootViewModel.currentUser.currency)
            }
            .sheet(isPresented: $showingMyQRCode) {
                if let currentUser = rootViewModel.dataManager?.currentUser {
                    MyQRCodeView(userData: UserQRCodeData(
                        userId: currentUser.userId,
                        name: currentUser.name,
                        emoji: currentUser.avatarEmoji ?? "👤",
                        currency: currentUser.currency.rawValue
                    ))
                }
            }
            .sheet(isPresented: $showingScanner, onDismiss: { showingDuplicateAlert = duplicateMessage != nil }) {
                QRCodeScannerView { userData in
                    // 将扫描到的朋友信息添加到朋友列表
                    // 如果朋友已存在，会自动更新其最新信息
                    let result = viewModel.addFriendFromQRCode(
                        userId: userData.userId,
                        named: userData.name,
                        emoji: userData.emoji,
                        currency: CurrencyCode(rawValue: userData.currency) ?? rootViewModel.currentUser.currency
                    )
                    if result == .isCurrentUser { duplicateMessage = L.qrcodeCannotAddSelf.localized }
                }
            }
            .alert(L.qrcodeAlertTitle.localized, isPresented: $showingDuplicateAlert) {
                Button(L.ok.localized, role: .cancel) { duplicateMessage = nil }
            } message: {
                Text(duplicateMessage ?? "")
            }
            .background(Color.appBackground)
    }
}

struct LedgerListView<Model: LedgerListViewModelProtocol>: View {
    @ObservedObject var viewModel: Model
    /// 两栏时（iPhone Duo）选中的账本，在右栏打开；nil 表示照常推进导航栈。
    var selection: Binding<UUID?>?
    @State private var pendingDeletion: LedgerSummaryViewData?
    @AppStorage("isArchivedLedgersExpanded") private var isArchivedLedgersExpanded = false

    var body: some View {
        container {
            if !viewModel.ledgers.isEmpty {
            Section(L.ledgersRecentUpdates.localized) {
                ForEach(viewModel.ledgers) { ledgerRow($0, isArchived: false) }
                .onDelete { indexSet in
                    if let first = indexSet.first, viewModel.ledgers.indices.contains(first) {
                        pendingDeletion = viewModel.ledgers[first]
                    }
                }
            }
            }
            if !viewModel.archivedLedgers.isEmpty {
                Section {
                    if isArchivedLedgersExpanded {
                        ForEach(viewModel.archivedLedgers) { ledgerRow($0, isArchived: true) }
                        .onDelete { indexSet in
                            if let first = indexSet.first, viewModel.archivedLedgers.indices.contains(first) {
                                pendingDeletion = viewModel.archivedLedgers[first]
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text(L.ledgersArchived.localized)
                        Spacer()
                        Button {
                            withAnimation {
                                isArchivedLedgersExpanded.toggle()
                            }
                        } label: {
                            Text(isArchivedLedgersExpanded ? L.collapse.localized : L.expand.localized)
                                .font(.subheadline)
                                .foregroundStyle(Color.accentColor)
                                .textCase(nil)
                        }
                    }
                }
            }
        }
        .overlay {
            if viewModel.ledgers.isEmpty && viewModel.archivedLedgers.isEmpty {
                ContentUnavailableView(L.ledgersEmpty.localized, systemImage: "person.2",
                                       description: Text(L.ledgersEmptyDesc.localized))
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.appBackground)
        .alert(L.ledgersDeleteConfirmTitle.localized, isPresented: Binding(get: { pendingDeletion != nil }, set: { newValue in
            if !newValue { pendingDeletion = nil }
        })) {
            Button(L.cancel.localized, role: .cancel) {
                pendingDeletion = nil
            }
            Button(L.delete.localized, role: .destructive) {
                if let ledger = pendingDeletion {
                    viewModel.deleteLedger(id: ledger.id)
                }
                pendingDeletion = nil
            }
        } message: {
            Text(L.ledgersDeleteConfirmMessage.localized)
        }
    }

    private func ledgerRow(_ ledger: LedgerSummaryViewData, isArchived: Bool) -> some View {
        ledgerLink(ledger) {
            LedgerSummaryRow(ledger: ledger, isArchived: isArchived)
        }
        .accessibilityLabel("\(ledger.name), \(L.ledgersMemberCount.localized(ledger.memberCount)), \(L.ledgersOutstanding.localized(ledger.outstandingDisplay))\(isArchived ? ", " + L.ledgersArchived.localized : "")")
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                if isArchived {
                    viewModel.unarchiveLedger(id: ledger.id)
                } else {
                    viewModel.archiveLedger(id: ledger.id)
                }
            } label: {
                Label(isArchived ? L.ledgersUnarchiveAction.localized : L.ledgersArchiveAction.localized,
                      systemImage: isArchived ? "arrow.uturn.left" : "archivebox")
            }
            .tint(isArchived ? .green : .orange)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                pendingDeletion = ledger
            } label: {
                Label(L.delete.localized, systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func container<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if let selection {
            List(selection: selection, content: content)
        } else {
            List(content: content)
        }
    }

    @ViewBuilder
    private func ledgerLink<RowLabel: View>(_ ledger: LedgerSummaryViewData, @ViewBuilder label: () -> RowLabel) -> some View {
        if selection != nil {
            NavigationLink(value: ledger.id, label: label)
                .foldableSidebarRow(isSelected: selection?.wrappedValue == ledger.id)
        } else {
            NavigationLink(value: ledger, label: label)
        }
    }
}

struct FriendListView<Model: FriendListViewModelProtocol>: View {
    @ObservedObject var viewModel: Model
    @State private var editingFriend: MemberSummaryViewData?
    @State private var pendingDeletion: MemberSummaryViewData?
    /// 还在账本里、不能删除的朋友，以及那些账本。
    @State private var blockedDeletion: (name: String, ledgers: String)?

    private func requestDeletion(of friend: MemberSummaryViewData) {
        let ledgers = viewModel.ledgerNames(withFriend: friend.id)
        if ledgers.isEmpty {
            pendingDeletion = friend
        } else {
            blockedDeletion = (friend.name, ledgers.joined(separator: ", "))
        }
    }

    var body: some View {
        List {
            ForEach(viewModel.friends) { friend in
                HStack(spacing: 12) {
                    Text(friend.displayAvatar)
                        .font(.largeTitle)
                        .frame(width: 50, height: 50)
                        .background(Circle().fill(Color.secondary.opacity(0.1)))
                    
                    VStack(alignment: .leading, spacing: 4) {
                        Text(friend.name)
                            .font(.headline)
                        Text(L.profileCurrencyLabel.localized(friend.currency.rawValue))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    
                    Spacer()
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
                .onTapGesture { editingFriend = friend }
                .accessibilityAddTraits(.isButton)
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button {
                        requestDeletion(of: friend)
                    } label: {
                        Label(L.delete.localized, systemImage: "trash")
                    }
                    .tint(.red)
                    
                    Button {
                        editingFriend = friend
                    } label: {
                        Label(L.edit.localized, systemImage: "pencil")
                    }
                    .tint(.blue)
                }
            }
        }
        .overlay {
            if viewModel.friends.isEmpty {
                ContentUnavailableView(L.friendsEmpty.localized, systemImage: "person.badge.plus",
                                       description: Text(L.friendsEmptyDesc.localized))
            }
        }
        .alert(L.friendsDeleteConfirmTitle.localized(pendingDeletion?.name ?? ""),
               isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } })) {
            Button(L.cancel.localized, role: .cancel) { }
            Button(L.delete.localized, role: .destructive) {
                if let friend = pendingDeletion { viewModel.deleteFriend(id: friend.id) }
            }
        }
        .alert(L.friendsDeleteBlockedTitle.localized,
               isPresented: Binding(get: { blockedDeletion != nil }, set: { if !$0 { blockedDeletion = nil } })) {
            Button(L.ok.localized, role: .cancel) { }
        } message: {
            Text(L.friendsDeleteBlockedMessage.localized(blockedDeletion?.name ?? "", blockedDeletion?.ledgers ?? ""))
        }
        .scrollContentBackground(.hidden)
        .background(Color.appBackground)
        .sheet(item: $editingFriend) { friend in
            EditFriendSheet(viewModel: viewModel, friend: friend)
        }
    }
}

struct LedgerSummaryRow: View {
    var ledger: LedgerSummaryViewData
    var isArchived: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "shared.with.you")
                .font(.title2)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(ledger.name)
                    .font(.headline)
                Text("\(L.ledgersMemberCount.localized(ledger.memberCount)) · \(L.ledgersOutstanding.localized(ledger.outstandingDisplay))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if isArchived {
                Text(L.ledgersArchivedTag.localized)
                    .font(.caption2)
                    .foregroundStyle(Color.appSecondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.secondary.opacity(0.12)))
            }
            Text(ledger.currency.rawValue)
                .font(.caption)
                .padding(6)
                .background(Capsule().fill(Color.secondary.opacity(0.1)))
        }
        .padding(.vertical, 6)
    }
}
