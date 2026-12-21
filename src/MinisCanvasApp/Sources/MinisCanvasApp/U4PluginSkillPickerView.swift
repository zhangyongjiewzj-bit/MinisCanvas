import SwiftUI
import AppKit
import MinisCore

// MARK: - U4 聊天输入区插件 / Skill 选择器
//
// 输入框左侧「插件」按钮（puzzlepiece 图标）→ popover 列出可选的技能
// 选中项以 chip（胶囊标签）挂在输入框上方，点 × 移除。
// 选中即把可见引用「@技能名」插入输入框草稿末尾（× 移除 chips = 同步删除引用）；
// 发送时从草稿提取 @引用 → 查技能目录（SkillCatalogLoader，条目带 SKILL.md 内容）
// → 把该技能 SKILL.md 内容注入本次消息系统提示（ChatStore.pickerContentInjectionFragment），
// 发送后草稿与选中项一并清空（本次消息语义）。

/// U4：选择器 popover 内容 —— 标题 + 搜索框 + 「技能 / 插件」分组列表。
struct PluginSkillPickerPopover: View {
    @Bindable var chat: ChatStore

    @State private var searchText = ""
    @Environment(\.themeTokens) private var theme
    @Environment(\.colorScheme) private var colorScheme

    private var ds: DSColors { DSColors.resolve(theme, colorScheme: colorScheme) }

    var body: some View {
        VStack(spacing: 0) {
            header
            DSDivider()
            searchField
            list
        }
        .frame(width: 300)
        .onAppear { refreshIfNeeded() }
    }

    // MARK: 头部

    private var header: some View {
        HStack(spacing: DS.Spacing.s8) {
            MinisIconView(.plugin, size: DS.IconSize.md, accessibilityLabel: "插件")
                .foregroundPalette(ds.accent.base)
            Text("插件与技能")
                .dsText(.label, .primary)
                .fontWeight(.semibold)
            Spacer()
            Text("已选 \(chat.selectedPickerItems.count)")
                .dsText(.micro, .tertiary)
                .monospacedDigit()
            Button {
                // R9 卡顿专项：刷新走后台重扫（U4 弹层交互路径不做主线程全盘扫描）
                chat.refreshPickerCatalogInBackground()
            } label: {
                MinisIconView(.refresh, size: 14, accessibilityLabel: "刷新")
            }
            .buttonStyle(.plain)
            .foregroundStyle(ds.fg.secondary)
            .help("刷新目录（重新扫描技能库与 MCP 配置）")
        }
        .padding(.horizontal, DS.Spacing.s12)
        .padding(.vertical, DS.Spacing.s8)
    }

    // MARK: 搜索框

    private var searchField: some View {
        HStack(spacing: DS.Spacing.s8) {
            MinisIconView(.search, size: DS.IconSize.sm, accessibilityLabel: "搜索")
            TextField("搜索插件 / 技能…", text: $searchText)
                .textFieldStyle(.plain)
                .dsFont(.label)
        }
        .padding(.horizontal, DS.Spacing.s8)
        .padding(.vertical, DS.Spacing.s8)
        .background(DS.Radius.shape(DS.Radius.sm).fill(ds.fill.subtle))
        .overlay(DS.Radius.shape(DS.Radius.sm).strokeBorder(ds.border, lineWidth: 1))
        .padding(.horizontal, DS.Spacing.s12)
        .padding(.top, DS.Spacing.s8)
    }

    // MARK: 列表

    private var filteredItems: [PickerCatalogItem] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return chat.pickerCatalog }
        return chat.pickerCatalog.filter { item in
            item.name.localizedCaseInsensitiveContains(query)
                || item.detail.localizedCaseInsensitiveContains(query)
        }
    }

    private var list: some View {
        let skills = filteredItems.filter { $0.kind == .skill }
        let plugins = filteredItems.filter { $0.kind == .plugin }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: DS.Spacing.s4) {
                if chat.isPickerCatalogLoading {
                    emptyHint("正在加载插件与技能…")
                } else if chat.pickerCatalog.isEmpty {
                    emptyHint("未发现插件 / 技能\n（尚无已审核启用的技能或 MCP 服务器）")
                } else if filteredItems.isEmpty {
                    emptyHint("没有匹配「\(searchText)」的插件 / 技能")
                } else {
                    if !skills.isEmpty {
                        sectionHeader("技能", count: skills.count)
                        ForEach(skills) { item in
                            itemRow(item)
                        }
                    }
                    if !plugins.isEmpty {
                        sectionHeader("插件（MCP）", count: plugins.count)
                        ForEach(plugins) { item in
                            itemRow(item)
                        }
                    }
                }
            }
            .padding(DS.Spacing.s8)
        }
        .frame(maxHeight: 320)
    }

    private func emptyHint(_ text: String) -> some View {
        Text(text)
            .dsText(.caption, .secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, DS.Spacing.s24)
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        HStack(spacing: DS.Spacing.s4) {
            Text(title)
                .dsText(.micro, .secondary)
                .fontWeight(.semibold)
            Text("\(count)")
                .dsText(.micro, .tertiary)
                .monospacedDigit()
        }
        .padding(.horizontal, DS.Spacing.s8)
        .padding(.top, DS.Spacing.s8)
        .padding(.bottom, DS.Spacing.s4)
    }

    // MARK: 条目行（点击切换选中）

    private func itemRow(_ item: PickerCatalogItem) -> some View {
        let selected = chat.selectedPickerItems.contains { $0.id == item.id }
        return Button {
            chat.togglePickerItem(item)
        } label: {
            HStack(spacing: DS.Spacing.s8) {
                u4ItemIcon(item, selected: selected)
                    .frame(width: DS.IconSize.sm, height: DS.IconSize.sm)
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.name)
                        .dsText(.label, selected ? .accent : .primary)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    if !item.detail.isEmpty {
                        Text(item.detail)
                            .dsText(.micro, .tertiary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: DS.Spacing.s4)
                if selected {
                    MinisIconView(.check, state: .active, size: 14, accessibilityLabel: "已选中")
                } else {
                    MinisIconView(.status, state: .disabled, size: 14, accessibilityLabel: "未选中")
                }
            }
            .padding(.horizontal, DS.Spacing.s8)
            .padding(.vertical, DS.Spacing.s4)
            .dsRowBackground(isSelected: selected, isHovered: false)
            .minisHoverFill()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!item.isEnabled)
        .help(item.detail.isEmpty ? item.name : "\(item.name) — \(item.detail)")
    }

    /// 首次打开且目录为空时后台加载（避免弹层交互路径同步扫描技能库）
    private func refreshIfNeeded() {
        if chat.pickerCatalog.isEmpty {
            chat.loadPickerCatalogInBackground()
        }
    }

}

// MARK: - U4 选中 chip 行（输入框上方，× 移除）

@MainActor
@ViewBuilder
private func u4ItemIcon(_ item: PickerCatalogItem, selected: Bool) -> some View {
    if item.kind == .skill {
        // K2 fallback: `wand.and.stars` has no existing MinisIcon case.
        DSColorReader { ds in
            Image(systemName: "wand.and.stars")
                .font(.system(size: DS.IconSize.xs))
                .foregroundStyle(selected ? ds.accent.base : ds.fg.secondary)
        }
    } else {
        MinisIconView(
            .plugin,
            state: selected ? .active : .normal,
            size: DS.IconSize.sm,
            accessibilityLabel: "插件"
        )
    }
}

/// 已选插件 / 技能的胶囊标签行：横向滚动，点 × 移除单个。
struct PickerSelectionChips: View {
    @Bindable var chat: ChatStore
    @Environment(\.themeTokens) private var theme
    @Environment(\.colorScheme) private var colorScheme

    private var ds: DSColors { DSColors.resolve(theme, colorScheme: colorScheme) }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DS.Spacing.s8) {
                ForEach(chat.selectedPickerItems) { item in
                    chip(item)
                }
            }
        }
    }

    private func chip(_ item: PickerCatalogItem) -> some View {
        HStack(spacing: DS.Spacing.s4) {
            u4ItemIcon(item, selected: true)
                .frame(width: DS.IconSize.xs, height: DS.IconSize.xs)
            Text(item.name)
                .dsFont(.micro)
                .lineLimit(1)
            Button {
                chat.deselectPickerItem(id: item.id)
            } label: {
                MinisIconView(.remove, size: 12, accessibilityLabel: "移除")
            }
            .buttonStyle(.plain)
            .help("移除 \(item.name)")
        }
        .padding(.horizontal, DS.Spacing.s8)
        .padding(.vertical, DS.Spacing.s4)
        .background(Capsule().fill(ds.accent.subtle))
        .foregroundStyle(ds.accent.base)
        .help("本次消息引用：\(item.name)（已插入 @\(item.name) 到草稿）")
    }
}
