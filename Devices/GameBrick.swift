import Foundation

extension DeviceDefinition {
    static let gameBrick = DeviceDefinition(
        id: "gamebrick", title: "GameBrick",
        vendorID: 0x4353, productID: 0x9b09,
        nameFragments: ["iine", "gamebrick", "l116"],
        reports: .keyboard6KRO, layout: .gameBrick,
        pairingSteps: [
            "1. 把手柄侧面的拨杆拨到 H 档。",
            "2. 长按配对键 3 秒，直到黄灯快闪。",
            "3. 在 Mac 蓝牙列表中连接「IINE-keyboard」。黄灯常亮后回到这里。"
        ],
        pairingHint: "如果看到 IINE-mouse，同时按配对键和 A 键 3–5 秒，灯闪一下后切回键盘模式。",
        buttons: [
            Button(id: "A", name: "语音键 A", key: HIDKey(usage: 4),
                   alternate: HIDKey(usage: 40), voice: .longPress),
            Button(id: "B", name: "语音键 B", key: HIDKey(usage: 5),
                   alternate: HIDKey(usage: 44), voice: .toggle),
            Button(id: "↑", name: "AI 入口 1", key: HIDKey(usage: 82)),
            Button(id: "↓", name: "AI 入口 2", key: HIDKey(usage: 81)),
            Button(id: "←", name: "AI 入口 3", key: HIDKey(usage: 80)),
            Button(id: "→", name: "AI 入口 4", key: HIDKey(usage: 79))
        ]
    )
}

// v1–v5 were GameBrick-only. Keep their A/B slot conversion out of new devices.
extension Profile {
    static func migrate(_ data: Data, version: Int) -> Profile? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let old = root["bindings"] as? [[String: Any]] else { return nil }
        func shortcut(_ raw: Any?) -> Shortcut? {
            guard let raw, JSONSerialization.isValidJSONObject(raw),
                  let data = try? JSONSerialization.data(withJSONObject: raw),
                  let decoded = try? JSONDecoder().decode(Shortcut.self, from: data), decoded.valid else { return nil }
            return decoded
        }
        func slot(_ row: [String: Any], _ kind: String) -> Shortcut? {
            shortcut(row[kind + "Shortcut"]) ?? shortcut(row[kind]) ?? shortcut((row[kind] as? [String: Any])?["shortcut"])
        }
        func voice(_ row: [String: Any]) -> [String: Shortcut] {
            let aRow = row["A"] as? [String: Any] ?? [:]
            let bRow = row["B"] as? [String: Any] ?? [:]
            let hold = shortcut(row["A.hold"]) ?? slot(aRow, "hold")
            let tap = shortcut(row["A.tap"]) ?? slot(aRow, "tap")
            let a = aRow["trigger"] as? String == "disabled" ? nil : hold ?? shortcut(row["A"]) ?? shortcut(aRow["shortcut"]) ?? tap
            let explicitB = bRow["trigger"] as? String == "disabled" ? nil : shortcut(row["B"]) ?? shortcut(bRow["shortcut"]) ?? shortcut(row["B.tap"]) ?? slot(bRow, "tap") ?? shortcut(row["B.hold"]) ?? slot(bRow, "hold")
            let b = bRow["trigger"] as? String == "disabled" ? nil : (explicitB == a || explicitB == nil ? tap : explicitB)
            var result: [String: Shortcut] = [:]
            result["A"] = a
            if b != a { result["B"] = b }
            return result
        }
        func normalizeDoubao(_ mapping: [String: Shortcut]) -> [String: Shortcut] {
            if mapping["A"] == DoubaoShortcuts.fn && (mapping["B"] == nil || mapping["B"] == DoubaoShortcuts.fn) {
                return ["A": DoubaoShortcuts.fn, "B": DoubaoShortcuts.rightOption]
            }
            return mapping
        }
        var result = Profile()
        result.inputMethod = root["inputMethod"] as? String
        for index in result.bindings.indices {
            let id = result.bindings[index].id
            guard let row = old.first(where: { $0["id"] as? String == id }) else { continue }
            let name = row["name"] as? String
            if let name, !(id == "A" && name == "按住说话"), !(id == "B" && name == "开始 / 结束说话") { result.bindings[index].name = name }
            if let usage = row["usage"] as? UInt32 { result.bindings[index].usage = usage }
            if let page = row["page"] as? UInt32 { result.bindings[index].page = page }
            if let key = row["hid"] as? [String: Any] {
                if let usage = key["usage"] as? UInt32 { result.bindings[index].usage = usage }
                if let page = key["page"] as? UInt32 { result.bindings[index].page = page }
            }
            if row["trigger"] as? String == "disabled" { continue }
            let hold = slot(row, "hold"), tap = slot(row, "tap")
            result.bindings[index].shortcut = (id == "A" ? hold ?? tap : tap ?? hold) ?? shortcut(row["shortcut"])
        }
        if version == 5, result.bindings[1].shortcut == result.bindings[0].shortcut || result.bindings[1].shortcut == nil {
            if let aRow = old.first(where: { $0["id"] as? String == "A" }),
               let tap = slot(aRow, "tap"), tap != result.bindings[0].shortcut {
                result.bindings[1].shortcut = tap
            } else { result.bindings[1].shortcut = nil }
        }
        if let methods = root["voiceMethods"] as? [String: [String: Any]] {
            result.voiceMethods = methods.mapValues(voice)
            if let mapping = result.voiceMethods?[DoubaoShortcuts.method] {
                result.voiceMethods?[DoubaoShortcuts.method] = normalizeDoubao(mapping)
            }
        }
        if result.inputMethod == DoubaoShortcuts.method {
            let current = Dictionary(uniqueKeysWithValues: result.bindings.prefix(2).compactMap { key in key.shortcut.map { (key.id, $0) } })
            let normalized = normalizeDoubao(current)
            for index in 0..<2 { result.bindings[index].shortcut = normalized[result.bindings[index].id] }
        }
        if result.inputMethod != nil, result.bindings[0].shortcut == result.bindings[1].shortcut {
            result.bindings[1].shortcut = nil
        }
        return result.valid ? result : nil
    }
}
