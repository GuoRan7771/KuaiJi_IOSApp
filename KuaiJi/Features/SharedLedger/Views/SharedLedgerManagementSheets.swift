//
//  SharedLedgerManagementSheets.swift
//  KuaiJi
//

import SwiftUI

struct AddFriendSheet<Model: FriendListViewModelProtocol>: View {
    @ObservedObject var viewModel: Model
    let defaultCurrency: CurrencyCode

    var body: some View {
        FriendFormSheet(title: L.friendsAddTitle.localized, currency: defaultCurrency) { name, emoji, currency in
            viewModel.addFriend(named: name, emoji: emoji, currency: currency)
        }
    }
}

struct EditFriendSheet<Model: FriendListViewModelProtocol>: View {
    @ObservedObject var viewModel: Model
    let friend: MemberSummaryViewData

    var body: some View {
        FriendFormSheet(title: L.friendsEditTitle.localized, name: friend.name,
                        emoji: friend.avatarEmoji, currency: friend.currency) { name, emoji, currency in
            viewModel.updateFriend(id: friend.id, name: name, currency: currency, emoji: emoji)
        }
    }
}

private struct FriendFormSheet: View {
    @Environment(\.dismiss) private var dismiss
    private let title: String
    private let onSave: (String, String, CurrencyCode) -> Void
    @State private var name: String
    @State private var selectedCurrency: CurrencyCode
    @State private var selectedEmoji: String
    @State private var showAllEmojis = false

    init(title: String, name: String = "", emoji: String? = nil, currency: CurrencyCode,
         onSave: @escaping (String, String, CurrencyCode) -> Void) {
        self.title = title
        self.onSave = onSave
        _name = State(initialValue: name)
        _selectedCurrency = State(initialValue: currency)
        _selectedEmoji = State(initialValue: emoji ?? "👤")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(L.friendsInfo.localized) {
                    TextField(L.friendsName.localized, text: $name)
                    Picker(L.friendsCurrency.localized, selection: $selectedCurrency) {
                        ForEach(CurrencyCode.allCases) { currency in
                            Text(currency.displayLabel).tag(currency)
                        }
                    }
                }
                
                Section {
                    VStack(spacing: 12) {
                        // 标题和"全部"按钮
                        HStack {
                            Text(L.friendsSelectAvatar.localized)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            
                            Spacer()
                            
                            Button {
                                showAllEmojis = true
                            } label: {
                                Text(L.all.localized)
                                    .font(.subheadline)
                                    .foregroundStyle(Color.appSelection)
                            }
                        }
                        
                        // Emoji 选择网格（默认显示前 12 个）
                        AvatarEmojiGrid(selection: $selectedEmoji)
                            .buttonStyle(.plain)
                    }
                    .padding(.vertical, 8)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.appBackground)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L.cancel.localized) { dismiss() }
                    .tint(Color.appTextPrimary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L.save.localized) {
                        onSave(name, selectedEmoji, selectedCurrency)
                        dismiss()
                    }
                    .tint(Color.appTextPrimary)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .sheet(isPresented: $showAllEmojis) {
                AllEmojisSheet(selectedEmoji: $selectedEmoji)
            }
        }
    }
}

struct CreateLedgerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var viewModel: LedgerListScreenModel
    @State private var ledgerName = ""
    @State private var selectedCurrency: CurrencyCode
    @State private var selectedMemberIds: Set<UUID> = []

    init(viewModel: LedgerListScreenModel) {
        self.viewModel = viewModel
        _selectedCurrency = State(initialValue: viewModel.currentUser.currency)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(L.createLedgerInfo.localized) {
                    TextField(L.createLedgerName.localized, text: $ledgerName)
                    Picker(L.createLedgerCurrency.localized, selection: $selectedCurrency) {
                        ForEach(CurrencyCode.allCases) { currency in
                            Text(currency.displayLabel).tag(currency)
                        }
                    }
                }
                
                Section {
                    HStack {
                        Text(viewModel.currentUser.displayAvatar)
                            .font(.title2)
                        Text(L.createLedgerMe.localized)
                            .font(.headline)
                        Spacer()
                        Image(systemName: "checkmark")
                            .foregroundStyle(.blue)
                    }
                } header: {
                    Text(L.createLedgerMembers.localized)
                } footer: {
                    Text(L.createLedgerSelectedCount.localized(selectedMemberIds.count + 1))
                }
                
                Section(L.createLedgerSelectFriends.localized) {
                    if viewModel.availableMembers.isEmpty {
                        // 至少要有一位朋友才能创建，说清楚「创建」为什么是灰的
                        Text(L.createLedgerNoFriends.localized)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(viewModel.availableMembers) { member in
                        Button {
                            if selectedMemberIds.contains(member.id) {
                                selectedMemberIds.remove(member.id)
                            } else {
                                selectedMemberIds.insert(member.id)
                            }
                        } label: {
                    HStack {
                                Text(member.displayAvatar)
                                    .font(.title2)
                                Text(member.name)
                                    .foregroundStyle(Color.appTextPrimary)
                        Spacer()
                                if selectedMemberIds.contains(member.id) {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.blue)
                    }
                }
            }
        }
    }
            }
            .scrollContentBackground(.hidden)
            .background(Color.appBackground)
            .navigationTitle(L.createLedgerTitle.localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L.cancel.localized) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L.createLedgerCreate.localized) {
                        var memberIds = Array(selectedMemberIds)
                        memberIds.append(viewModel.currentUser.id)
                        viewModel.createLedger(name: ledgerName, memberIds: memberIds, currency: selectedCurrency)
                        dismiss()
                    }
                    .disabled(ledgerName.isEmpty || selectedMemberIds.count < 1)
                }
            }
        }
    }
}

// MARK: - 个人信息编辑视图

struct ProfileEditView: View {
    @Environment(\.dismiss) private var dismiss
    let currentUser: UserProfile
    let onSave: (String, String, CurrencyCode) -> Void
    
    @State private var name: String
    @State private var selectedEmoji: String
    @State private var selectedCurrency: CurrencyCode
    @State private var showAllEmojis = false

    init(currentUser: UserProfile, onSave: @escaping (String, String, CurrencyCode) -> Void) {
        self.currentUser = currentUser
        self.onSave = onSave
        _name = State(initialValue: currentUser.name)
        _selectedEmoji = State(initialValue: currentUser.avatarEmoji ?? "👤")
        _selectedCurrency = State(initialValue: currentUser.currency)
    }
    
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(L.profileNamePlaceholder.localized, text: $name)
                        .font(.body)
                } header: {
                    Text(L.profileName.localized)
                } footer: {
                    Text(L.profileNameFooter.localized)
                        .font(.caption)
                }
                
                Section {
                    Picker(selection: $selectedCurrency) {
                        ForEach(CurrencyCode.allCases) { currency in
                            Text(currency.displayLabel).tag(currency)
                        }
                    } label: {
                        Text(L.profileCurrencyPicker.localized)
                            .foregroundStyle(Color.appLedgerContentText)
                    }
                    .pickerStyle(.menu)
                } header: {
                    Text(L.profileCurrency.localized)
                }
                
                Section {
                    VStack(spacing: 16) {
                        // 当前选中的头像预览
                        HStack {
                            Text(L.profileCurrentAvatar.localized)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(selectedEmoji)
                                .font(.system(size: 50))
                                .frame(width: 70, height: 70)
                                .background(
                                    Circle()
                                        .fill(Color.appSelection.opacity(0.1))
                                )
                        }
                        .padding(.vertical, 8)
                        
                        Divider()
                        
                        // 标题和"全部"按钮
                        HStack {
                            Text(L.onboardingAvatarSection.localized)
                                .font(.subheadline)
                                .foregroundStyle(Color.appLedgerContentText)
                            
                            Spacer()
                            
                            Button {
                                showAllEmojis = true
                            } label: {
                                Text(L.all.localized)
                                    .font(.subheadline)
                                    .foregroundStyle(Color.appLedgerContentText)
                            }
                        }
                        
                        // Emoji 选择网格（默认显示前 12 个）
                        AvatarEmojiGrid(selection: $selectedEmoji)
                        .buttonStyle(.plain)
                        .padding(.vertical, 8)
                    }
                } header: {
                    Text(L.profileAvatar.localized)
                } footer: {
                    Text(L.profileAvatarFooter.localized)
                        .font(.caption)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.appBackground)
            .navigationTitle(L.profileEdit.localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L.cancel.localized) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L.save.localized) {
                        onSave(name, selectedEmoji, selectedCurrency)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .sheet(isPresented: $showAllEmojis) {
                AllEmojisSheet(selectedEmoji: $selectedEmoji)
            }
        }
    }
}
