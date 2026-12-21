import Testing
import Foundation
import MinisCore
@testable import MinisCanvasApp

/// E03：目录里有同名的技能或插件时，选了哪一项就注入哪一项，不再取排在前面的那个。
@Suite("选择器同名项 E03")
struct PickerSameNameE03Tests {
    private let plugin1 = PickerCatalogItem(id: "plugin:11111111-aaaa", kind: .plugin, name: "docs", detail: "p1")
    private let plugin2 = PickerCatalogItem(id: "plugin:22222222-bbbb", kind: .plugin, name: "docs", detail: "p2")
    private let skill = PickerCatalogItem(id: "skill:docs", kind: .skill, name: "docs", detail: "s")
    private let other = PickerCatalogItem(id: "skill:other", kind: .skill, name: "other", detail: "o")

    @Test func uniqueNameKeepsPlainReference() {
        let catalog = [other, plugin1]
        #expect(ChatStore.pickerReferenceLabel(for: other, in: catalog) == "other")
        #expect(ChatStore.pickerItems(referencedIn: "看 @other", catalog: catalog).map(\.id) == ["skill:other"])
    }

    @Test func selectingTheSecondSameNamePluginResolvesToTheSecond() {
        let catalog = [plugin1, plugin2]
        let label2 = ChatStore.pickerReferenceLabel(for: plugin2, in: catalog)
        #expect(label2 != ChatStore.pickerReferenceLabel(for: plugin1, in: catalog))
        let resolved = ChatStore.pickerItems(referencedIn: "请用 @\(label2)", catalog: catalog)
        #expect(resolved.map(\.id) == ["plugin:22222222-bbbb"])
    }

    @Test func skillAndPluginWithTheSameNameAreResolvedByKind() {
        let catalog = [skill, plugin1]
        let pluginLabel = ChatStore.pickerReferenceLabel(for: plugin1, in: catalog)
        let skillLabel = ChatStore.pickerReferenceLabel(for: skill, in: catalog)
        #expect(pluginLabel != skillLabel)
        #expect(ChatStore.pickerItems(referencedIn: "@\(pluginLabel)", catalog: catalog).map(\.id) == ["plugin:11111111-aaaa"])
        #expect(ChatStore.pickerItems(referencedIn: "@\(skillLabel)", catalog: catalog).map(\.id) == ["skill:docs"])
    }

    @MainActor
    @Test func toggleWritesAndRemovesTheDisambiguatedReference() {
        let chat = ChatStore()
        chat.pickerCatalogLoader = { [plugin1, plugin2] in [plugin1, plugin2] }
        chat.loadPickerCatalog()
        chat.togglePickerItem(plugin2)
        let label = ChatStore.pickerReferenceLabel(for: plugin2, in: [plugin1, plugin2])
        #expect(chat.draftText == "@" + label)
        chat.deselectPickerItem(id: plugin2.id)
        #expect(chat.draftText.isEmpty)
    }
}
