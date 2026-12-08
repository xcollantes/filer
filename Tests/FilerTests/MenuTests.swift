import Testing
@testable import Filer

@Test func menuTableHasNoDuplicateShortcuts() {
    var seen: [String: String] = [:]
    for spec in AppDelegate.menuTable where !spec.key.isEmpty {
        let combo = "\(spec.mods.rawValue)|\(spec.key.lowercased())"
        #expect(seen[combo] == nil,
                "\(spec.title) reuses the shortcut of \(seen[combo] ?? "")")
        seen[combo] = spec.title
    }
    #expect(seen.count > 40)
}

@Test func everyMenuItemSitsInAKnownMenu() {
    let menus = Set(AppDelegate.menuOrder)
    #expect(AppDelegate.menuTable.allSatisfy { menus.contains($0.menu) })
}
