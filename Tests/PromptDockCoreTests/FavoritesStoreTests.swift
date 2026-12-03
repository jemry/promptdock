import Foundation
import Testing
@testable import PromptDockCore

@Suite struct FavoritesStoreTests {

    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("favorites-\(UUID().uuidString).json")
    }

    @Test func toggleAddsAndRemoves() throws {
        let store = FavoritesStore(fileURL: tempURL())
        #expect(store.ids.isEmpty)

        #expect(try store.toggle("a") == ["a"])
        #expect(try store.toggle("b") == ["a", "b"])
        #expect(try store.toggle("a") == ["b"])   // 再点一次取消
    }

    @Test func persistsAcrossInstances() throws {
        let url = tempURL()
        _ = try FavoritesStore(fileURL: url).toggle("im-soul")
        _ = try FavoritesStore(fileURL: url).toggle("prompt")
        _ = try FavoritesStore(fileURL: url).toggle("im-soul")

        let reopened = FavoritesStore(fileURL: url)
        #expect(reopened.ids == ["prompt"])
    }

    @Test func corruptFileStartsEmptyAndStaysUsable() throws {
        let url = tempURL()
        try "{ not json".write(to: url, atomically: true, encoding: .utf8)

        let store = FavoritesStore(fileURL: url)
        #expect(store.ids.isEmpty)
        #expect(try store.toggle("a") == ["a"])

        // 保存成功后文件恢复正常
        #expect(FavoritesStore(fileURL: url).ids == ["a"])
    }

    @Test func staleIDsKeptUntouched() throws {
        // 条目从配置删除后收藏 id 原样保留（失效与否由面板按当前库判断，存储不清洗）
        let url = tempURL()
        _ = try FavoritesStore(fileURL: url).toggle("gone-prompt")
        #expect(FavoritesStore(fileURL: url).ids == ["gone-prompt"])
    }
}
