import Foundation
import Synchronization
import Testing
@testable import PromptDockCore

/// 命令目录装配（spec 16.2、16.9）：关闭时零读取；各来源只在对应开关生效时读取。
@Suite struct CommandCatalogAssemblerTests {

    final class Calls: Sendable {
        private let counts = Mutex<[String: Int]>([:])
        func hit(_ name: String) { counts.withLock { $0[name, default: 0] += 1 } }
        func count(_ name: String) -> Int { counts.withLock { $0[name] ?? 0 } }
        var total: Int { counts.withLock { $0.values.reduce(0, +) } }
    }

    private func item(_ id: String, _ cmd: String, _ kind: CommandSourceKind, hidden: Bool = false) -> CommandItem {
        CommandItem(id: id, sourceKind: kind, sourceLabel: "test", title: id, cmd: cmd, category: "测试",
                    hidden: hidden)
    }

    private func sources(_ calls: Calls) -> CommandCatalogSources {
        CommandCatalogSources(
            zshrc: { calls.hit("zshrc"); return [self.item("auto:zshrc:a", "a", .autoZshrc)] },
            scripts: { calls.hit("scripts"); return [self.item("auto:script:b", "b", .autoScript)] },
            pinboards: {
                calls.hit("pinboards")
                return CommandPinboardRead(items: [self.item("pinboard:1", "secret", .pinboard)],
                                           status: PasteSyncStatus(ok: true, count: 1))
            },
            store: {
                calls.hit("store")
                return CommandStoreData(custom: [self.item("cmd:c", "c", .custom),
                                                 self.item("cmd:h", "h", .custom, hidden: true)])
            }
        )
    }

    @Test func disabledReadsNothing() {
        let calls = Calls()
        let all = CommandScanSettings(enabled: false, scanZshrc: true, scanScripts: true,
                                      scanPastePinboards: true, aiGenerate: true)
        let catalog = CommandCatalogAssembler.assemble(all, sources: sources(calls))
        #expect(calls.total == 0)
        #expect(catalog == .empty)
    }

    @Test func enabledWithoutSourcesReadsOnlyStore() {
        let calls = Calls()
        let catalog = CommandCatalogAssembler.assemble(CommandScanSettings(enabled: true), sources: sources(calls))
        #expect(calls.count("store") == 1)
        #expect(calls.count("zshrc") == 0 && calls.count("scripts") == 0 && calls.count("pinboards") == 0)
        #expect(catalog.visible.map(\.id) == ["cmd:c"])
        #expect(catalog.all.map(\.id) == ["cmd:c", "cmd:h"])
        #expect(catalog.pasteStatus == nil)
    }

    @Test func eachSourceReadOnlyWhenItsSwitchIsOn() {
        for (zshrc, scripts, paste) in [(true, false, false), (false, true, false), (false, false, true)] {
            let calls = Calls()
            let s = CommandScanSettings(enabled: true, scanZshrc: zshrc, scanScripts: scripts, scanPastePinboards: paste)
            let catalog = CommandCatalogAssembler.assemble(s, sources: sources(calls))
            #expect(calls.count("zshrc") == (zshrc ? 1 : 0))
            #expect(calls.count("scripts") == (scripts ? 1 : 0))
            #expect(calls.count("pinboards") == (paste ? 1 : 0))
            #expect(catalog.visible.contains { $0.id == "auto:zshrc:a" } == zshrc)
            #expect(catalog.visible.contains { $0.id == "auto:script:b" } == scripts)
            #expect(catalog.visible.contains { $0.id == "pinboard:1" } == paste)
            #expect((catalog.pasteStatus != nil) == paste)
        }
    }
}
