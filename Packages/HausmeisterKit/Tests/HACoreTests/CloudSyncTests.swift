import Foundation
@testable import HACore
import Testing

@MainActor
@Suite("iCloud sync")
struct CloudSyncTests {
    /// A device: one local value, its own sync state.
    @MainActor
    final class Device {
        var value: Data?
        var readFails = false
        let suite = "CloudSyncTests.\(UUID().uuidString)"
        let stateStore = InMemorySecureStore()
        let item: (Device) -> CloudSyncItem

        init(_ text: String? = nil, cloud: InMemoryCloudStore, rule: CloudSyncItem.ConflictRule = .cloudWins, propagates: Bool = true) {
            value = text.map { Data($0.utf8) }
            item = { device in
                CloudSyncItem(key: "k", store: cloud, conflictRule: rule, propagatesDeletion: propagates,
                              read: { if device.readFails { throw KeychainError(status: -25308) }; return device.value },
                              write: { device.value = $0 })
            }
        }

        var text: String? {
            get { value.map { String(decoding: $0, as: UTF8.self) } }
            set { value = newValue.map { Data($0.utf8) } }
        }
        var engine: CloudSyncEngine { CloudSyncEngine(stateStore: stateStore, defaults: UserDefaults(suiteName: suite)!) }
        @discardableResult func sync() -> CloudSyncEngine.Report { engine.sync([item(self)]) }
    }

    @Test func changesTravelBothWays() {
        let cloud = InMemoryCloudStore()
        let phone = Device("a", cloud: cloud), pad = Device(cloud: cloud)
        phone.sync()
        #expect(pad.sync().pulled == ["k"])
        #expect(pad.text == "a")
        pad.text = "b"
        #expect(pad.sync().pulled.isEmpty)
        phone.sync()
        #expect(phone.text == "b")
        #expect(phone.sync().pulled.isEmpty)
    }

    @Test func deletionTravels() {
        let cloud = InMemoryCloudStore()
        let phone = Device("a", cloud: cloud), pad = Device(cloud: cloud)
        phone.sync(); pad.sync()
        phone.text = nil
        phone.sync(); pad.sync()
        #expect(pad.text == nil)
        pad.text = "new"
        pad.sync(); phone.sync()
        #expect(phone.text == "new")
    }

    @Test func settingsPreferICloudOnFirstContact() {
        let cloud = InMemoryCloudStore()
        let phone = Device("a", cloud: cloud), pad = Device("b", cloud: cloud)
        phone.sync(); pad.sync()
        #expect(pad.text == "a")
    }

    @Test func differentSecretsAreNeverReplacedSilently() throws {
        let cloud = InMemoryCloudStore()
        let phone = Device("key1", cloud: cloud, rule: .ask), pad = Device("key2", cloud: cloud, rule: .ask)
        phone.sync()
        #expect(pad.sync().conflicts == ["k"])
        #expect(pad.text == "key2")
        #expect(try cloud.load("k")?.value == Data("key1".utf8))

        try pad.engine.resolve(pad.item(pad), useCloud: false)
        #expect(pad.sync() == .init())
        phone.sync()
        #expect(phone.text == "key2")
    }

    @Test func conflictCanBeResolvedWithICloud() throws {
        let cloud = InMemoryCloudStore()
        let phone = Device("key1", cloud: cloud, rule: .ask), pad = Device("key2", cloud: cloud, rule: .ask)
        phone.sync(); pad.sync()
        try pad.engine.resolve(pad.item(pad), useCloud: true)
        #expect(pad.text == "key1")
        #expect(pad.sync() == .init())
    }

    @Test func emptiedICloudDeletesNothingAndStaysEmpty() throws {
        let cloud = InMemoryCloudStore()
        let phone = Device("a", cloud: cloud)
        phone.sync()
        try cloud.delete("k")
        phone.sync()
        #expect(phone.text == "a")
        #expect(try cloud.load("k") == nil)
        phone.text = "b"
        phone.sync()
        #expect(try cloud.load("k")?.value == Data("b".utf8))
    }

    @Test func unreadableValueIsNotADeletion() throws {
        let cloud = InMemoryCloudStore()
        let phone = Device("a", cloud: cloud)
        phone.sync()
        phone.readFails = true
        phone.sync()
        #expect(try cloud.load("k")?.value == Data("a".utf8))
    }

    /// Restored on a new device: settings came along, device-only Keychain items did not.
    /// Reinstalled: the other way round. Either way the missing value must come back.
    @Test(arguments: [true, false]) func restoreAndReinstallAreNotDeletions(restore: Bool) throws {
        let cloud = InMemoryCloudStore()
        let phone = Device("a", cloud: cloud)
        phone.sync()
        phone.text = nil
        if restore { try phone.stateStore.delete(account: "state") }
        else { UserDefaults(suiteName: phone.suite)!.removeObject(forKey: CloudSyncEngine.markerKey) }
        phone.sync()
        #expect(phone.text == "a")
    }

    /// A login rejected here (perhaps by another server on a foreign network) must not sign
    /// out the other devices; a newer login from iCloud is taken over.
    @Test func lostLoginStaysInICloud() throws {
        let cloud = InMemoryCloudStore()
        let phone = Device("t1", cloud: cloud, rule: .ask, propagates: false), pad = Device(cloud: cloud, rule: .ask, propagates: false)
        phone.sync(); pad.sync()
        phone.text = nil
        #expect(phone.sync() == .init())
        #expect(try cloud.load("k")?.value == Data("t1".utf8))
        pad.text = "t2"
        pad.sync(); phone.sync()
        #expect(phone.text == "t2")
    }

    @Test func forgottenValuesComeBack() {
        let cloud = InMemoryCloudStore()
        let phone = Device("a", cloud: cloud)
        phone.sync()
        phone.text = nil
        phone.engine.forget { $0 == "k" }
        phone.sync()
        #expect(phone.text == "a")
    }

    @Test func sameExternalAddressIsOneHome() {
        let low = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, high = UUID(uuidString: "F0000000-0000-0000-0000-000000000001")!
        let external = URL(string: "https://ha.example.com"), local = URL(string: "http://192.168.1.10:8123")
        let phone = HAServerConfiguration(id: high, name: "Home", internalURL: local, externalURL: external)
        let pad = HAServerConfiguration(id: low, name: "Home", internalURL: nil, externalURL: external)
        #expect(CloudHome.cloudID(for: phone, among: [phone, pad]) == low)
        #expect(CloudHome.cloudID(for: pad, among: [phone]) == high)
        #expect(CloudHome.cloudID(for: phone, among: []) == high)
        #expect(CloudHome.unique([phone, pad].map { CloudHome(server: $0, hasLogin: true) }).map(\.id) == [low])

        // The same private address can be another house.
        let here = HAServerConfiguration(id: high, name: "A", internalURL: local, externalURL: nil)
        let there = HAServerConfiguration(id: low, name: "B", internalURL: local, externalURL: nil)
        #expect(CloudHome.cloudID(for: here, among: [there]) == high)
    }
}
