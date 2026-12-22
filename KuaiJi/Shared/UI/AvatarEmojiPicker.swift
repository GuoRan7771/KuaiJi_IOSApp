//
//  AvatarEmojiPicker.swift
//  KuaiJi
//
//  头像 emoji 的列表和选择界面，首次设置、个人资料、朋友共用。
//

import SwiftUI

enum AvatarEmoji {
    /// 黄色表情 + 职位 emoji
    static let all: [String] = [
        // 基础黄色表情
        "😀", "😃", "😄", "😁", "😆", "😅", "🤣", "😂", "🙂", "🙃", "😉", "😊",
        "😇", "🥰", "😍", "🤩", "😘", "😗", "😚", "😙", "🥲", "😋", "😛", "😜",
        "🤪", "😝", "🤑", "🤗", "🤭", "🤫", "🤔", "🤐", "🤨", "😐", "😑", "😶",
        "😏", "😒", "🙄", "😬", "🤥", "😌", "😔", "😪", "🤤", "😴", "😷", "🤒",
        "🤕", "🤢", "🤮", "🤧", "🥵", "🥶", "😶‍🌫️", "🥴", "😵", "🤯", "🤠", "🥳",
        "🥸", "😎", "🤓", "🧐", "😕", "😟", "🙁", "😮", "😯", "😲", "😳", "🥺",
        "😦", "😧", "😨", "😰", "😥", "😢", "😭", "😱", "😖", "😣", "😞", "😓",
        "😩", "😫", "🥱", "😤", "😡", "😠", "🤬",
        // 职位和角色 emoji
        "👨‍⚕️", "👩‍⚕️", "👨‍🎓", "👩‍🎓", "👨‍🏫", "👩‍🏫", "👨‍⚖️", "👩‍⚖️", "👨‍🌾", "👩‍🌾",
        "👨‍🍳", "👩‍🍳", "👨‍🔧", "👩‍🔧", "👨‍🏭", "👩‍🏭", "👨‍💼", "👩‍💼", "👨‍🔬", "👩‍🔬",
        "👨‍💻", "👩‍💻", "👨‍🎤", "👩‍🎤", "👨‍🎨", "👩‍🎨", "👨‍✈️", "👩‍✈️", "👨‍🚀", "👩‍🚀",
        "👨‍🚒", "👩‍🚒", "👮‍♂️", "👮‍♀️", "🕵️‍♂️", "🕵️‍♀️", "💂‍♂️", "💂‍♀️", "👷‍♂️", "👷‍♀️",
        "🤴", "👸", "👳‍♂️", "👳‍♀️", "👲", "🧕", "🤵‍♂️", "🤵‍♀️", "👰‍♂️", "👰‍♀️",
        "🤰", "🤱", "👶", "🧒", "👦", "👧", "🧑", "👨", "👩", "🧓", "👴", "👵",
        // 超级英雄和幻想角色
        "🦸‍♂️", "🦸‍♀️", "🦹‍♂️", "🦹‍♀️", "🧙‍♂️", "🧙‍♀️", "🧚‍♂️", "🧚‍♀️", "🧛‍♂️", "🧛‍♀️",
        "🧜‍♂️", "🧜‍♀️", "🧝‍♂️", "🧝‍♀️", "🧞‍♂️", "🧞‍♀️", "🧟‍♂️", "🧟‍♀️",
        // 其他常用
        "👤", "👥", "🫂", "👣"
    ]
}

/// 头像 emoji 网格（前 12 个）；其余的在 `AllEmojisSheet` 里选。
struct AvatarEmojiGrid: View {
    @Binding var selection: String

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
            ForEach(AvatarEmoji.all.prefix(12), id: \.self) { emoji in
                Button {
                    selection = emoji
                } label: {
                    AvatarEmojiCell(emoji: emoji, fontSize: 32, side: 50, isSelected: selection == emoji)
                }
            }
        }
    }
}

private struct AvatarEmojiCell: View {
    let emoji: String
    let fontSize: CGFloat
    let side: CGFloat
    let isSelected: Bool

    var body: some View {
        Text(emoji)
            .font(.system(size: fontSize))
            .frame(width: side, height: side)
            .background(
                Circle()
                    .fill(isSelected ? Color.appSelection.opacity(0.2) : Color.secondary.opacity(0.1))
            )
            .overlay(
                Circle()
                    .strokeBorder(isSelected ? Color.appSelection : Color.clear, lineWidth: 2)
            )
    }
}

// MARK: - 全部 Emoji 选择器
struct AllEmojisSheet: View {
    @Binding var selectedEmoji: String
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 16) {
                    ForEach(AvatarEmoji.all, id: \.self) { emoji in
                        Button {
                            selectedEmoji = emoji
                            dismiss()
                        } label: {
                            AvatarEmojiCell(emoji: emoji, fontSize: 40, side: 55, isSelected: selectedEmoji == emoji)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle(L.onboardingAllEmojis.localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Text(L.done.localized)
                            .fontWeight(.semibold)
                    }
                }
            }
        }
    }
}
