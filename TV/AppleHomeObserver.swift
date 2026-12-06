import Combine
import Foundation
@preconcurrency import HomeKit

struct TVHomeScene: Identifiable {
    let id: UUID
    let homeID: UUID
    let name: String
    let homeName: String
    let lastExecution: Date?
    let actions: [String]
}

struct TVHomeAccessory: Identifiable {
    let id: UUID
    let name: String
    let location: String
}

@MainActor
final class AppleHomeObserver: NSObject, ObservableObject {
    @Published private(set) var scenes: [TVHomeScene] = []
    @Published private(set) var unreachable: [TVHomeAccessory] = []
    @Published private(set) var status = "Apple Home is disconnected."
    @Published private(set) var executing: UUID?
    @Published private(set) var isConnected = false

    private weak var monitor: HouseMonitor?
    private var manager: HMHomeManager?
    private var accessories: [UUID: HMAccessory] = [:]
    private var subscriptions: Set<UUID> = []
    private let preferenceKey = "housecall.appleHomeEnabled"

    private let observedTypes: Set<String> = [
        HMCharacteristicTypePowerState, HMCharacteristicTypeActive,
        HMCharacteristicTypeContactState, HMCharacteristicTypeMotionDetected,
        HMCharacteristicTypeCurrentDoorState, HMCharacteristicTypeCurrentLockMechanismState,
        HMCharacteristicTypeCurrentPosition, HMCharacteristicTypeCurrentTemperature
    ]

    func resume(_ monitor: HouseMonitor) {
        self.monitor = monitor
        if UserDefaults.standard.bool(forKey: preferenceKey) { connect(monitor) }
    }

    func connect(_ monitor: HouseMonitor) {
        self.monitor = monitor
        UserDefaults.standard.set(true, forKey: preferenceKey)
        guard manager == nil else { return }
        status = "Connecting to Apple Home…"
        let manager = HMHomeManager()
        self.manager = manager
        manager.delegate = self
    }

    func suspend() {
        manager?.delegate = nil
        manager?.homes.forEach { $0.delegate = nil }
        for accessory in accessories.values { accessory.delegate = nil }
        manager = nil
        accessories.removeAll()
        subscriptions.removeAll()
        scenes = []
        unreachable = []
        isConnected = false
        status = "Apple Home is disconnected."
    }

    func disconnect() {
        UserDefaults.standard.removeObject(forKey: preferenceKey)
        suspend()
    }

    var wasRequested: Bool { UserDefaults.standard.bool(forKey: preferenceKey) }

    private func refresh(_ sender: HMHomeManager) {
        guard sender === manager else { return }
        let access = sender.authorizationStatus
        guard access.contains(.authorized) else {
            isConnected = false
            scenes = []
            unreachable = []
            accessories.values.forEach { $0.delegate = nil }
            accessories.removeAll()
            subscriptions.removeAll()
            status = access.contains(.determined) || access.contains(.restricted)
                ? "Apple Home access is unavailable. Check this app’s Home permissions."
                : "Waiting for Apple Home permission…"
            return
        }
        isConnected = true
        let homes = sender.homes
        let currentIDs = Set(homes.flatMap(\.accessories).map(\.uniqueIdentifier))
        for id in Array(accessories.keys) where !currentIDs.contains(id) {
            accessories.removeValue(forKey: id)?.delegate = nil
        }
        scenes = homes.flatMap { home in
            home.actionSets.map {
                TVHomeScene(id: $0.uniqueIdentifier, homeID: home.uniqueIdentifier,
                            name: $0.name, homeName: home.name, lastExecution: $0.lastExecutionDate,
                            actions: $0.actions.map(actionSummary).sorted())
            }
        }.sorted { ($0.homeName, $0.name) < ($1.homeName, $1.name) }
        for home in homes {
            home.delegate = self
            for accessory in home.accessories {
                accessories[accessory.uniqueIdentifier] = accessory
                accessory.delegate = self
                for service in accessory.services {
                    for characteristic in service.characteristics where
                        observedTypes.contains(characteristic.characteristicType)
                        && characteristic.properties.contains(HMCharacteristicPropertySupportsEventNotification)
                        && subscriptions.insert(characteristic.uniqueIdentifier).inserted {
                        characteristic.enableNotification(true) { [weak self] error in
                            guard let error else { return }
                            Task { @MainActor in
                                guard let self, self.manager === sender else { return }
                                self.subscriptions.remove(characteristic.uniqueIdentifier)
                                self.monitor?.record(.home, subject: accessory.name,
                                    detail: "Could not observe \(characteristic.localizedDescription). \(error.localizedDescription)")
                            }
                        }
                    }
                }
            }
        }
        refreshUnreachable()
        status = homes.isEmpty ? "No homes are available to this Apple TV."
            : "\(accessories.count) accessories exposed by Apple Home"
    }

    private func refreshUnreachable() {
        unreachable = (manager?.homes ?? []).flatMap { home in
            home.accessories.filter { !$0.isReachable }.map { accessory in
                TVHomeAccessory(id: accessory.uniqueIdentifier, name: accessory.name,
                    location: [home.name, accessory.room?.name].compactMap { $0 }.joined(separator: " · "))
            }
        }.sorted { ($0.location, $0.name) < ($1.location, $1.name) }
    }

    private func actionSummary(_ action: HMAction) -> String {
        guard let write = action as? HMCharacteristicWriteAction<NSCopying> else {
            return "Action details unavailable"
        }
        let characteristic = write.characteristic
        let accessory = characteristic.service?.accessory
        let label = [accessory?.room?.name, accessory?.name, characteristic.localizedDescription]
            .compactMap { $0 }.joined(separator: " · ")
        if characteristic.characteristicType == HMCharacteristicTypePowerState,
           let number = write.targetValue as? NSNumber {
            return "\(label) → \(number.boolValue ? "On" : "Off")"
        }
        if observedTypes.contains(characteristic.characteristicType),
           let number = write.targetValue as? NSNumber {
            return "\(label) → \(number)"
        }
        return label
    }

    func execute(_ scene: TVHomeScene) {
        guard executing == nil, let monitor, monitor.active, monitor.activeRun == nil,
              let home = manager?.homes.first(where: { $0.uniqueIdentifier == scene.homeID }),
              let actionSet = home.actionSets.first(where: { $0.uniqueIdentifier == scene.id }) else { return }
        monitor.beginRun(scene.name)
        guard let run = monitor.activeRun else { return }
        executing = scene.id
        monitor.record(.home, subject: scene.name, detail: "Apple TV requested scene execution.")
        home.executeActionSet(actionSet) { [weak self] error in
            Task { @MainActor in
                self?.executing = nil
                let detail = error.map { "Apple Home reported an error. \($0.localizedDescription)" }
                    ?? "Apple Home completed the scene request."
                monitor.recordRunResult(.home, runID: run, subject: scene.name, detail: detail)
            }
        }
    }
}

extension AppleHomeObserver: HMHomeManagerDelegate, HMHomeDelegate, HMAccessoryDelegate {
    nonisolated func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
        Task { @MainActor in refresh(manager) }
    }

    nonisolated func homeManager(_ manager: HMHomeManager, didUpdate status: HMHomeManagerAuthorizationStatus) {
        Task { @MainActor in refresh(manager) }
    }

    nonisolated func home(_ home: HMHome, didAdd accessory: HMAccessory) { refreshCatalog() }
    nonisolated func home(_ home: HMHome, didRemove accessory: HMAccessory) { refreshCatalog() }
    nonisolated func home(_ home: HMHome, didAdd actionSet: HMActionSet) { refreshCatalog() }
    nonisolated func home(_ home: HMHome, didRemove actionSet: HMActionSet) { refreshCatalog() }

    private nonisolated func refreshCatalog() {
        Task { @MainActor in if let manager { refresh(manager) } }
    }

    nonisolated func accessoryDidUpdateReachability(_ accessory: HMAccessory) {
        Task { @MainActor in
            guard accessories[accessory.uniqueIdentifier] === accessory else { return }
            refreshUnreachable()
            monitor?.record(.home, subject: accessory.name,
                detail: accessory.isReachable ? "Apple Home reports reachable." : "Apple Home reports no response.",
                homeReachable: accessory.isReachable)
        }
    }

    nonisolated func accessory(_ accessory: HMAccessory, service: HMService,
                               didUpdateValueFor characteristic: HMCharacteristic) {
        Task { @MainActor in
            guard accessories[accessory.uniqueIdentifier] === accessory,
                  observedTypes.contains(characteristic.characteristicType) else { return }
            let display: String
            if characteristic.characteristicType == HMCharacteristicTypePowerState,
               let value = characteristic.value as? NSNumber {
                display = value.boolValue ? "On" : "Off"
            } else if let value = characteristic.value {
                display = String(describing: value)
            } else {
                display = "Unknown"
            }
            monitor?.record(.home, subject: accessory.name,
                detail: "\(service.name) · \(characteristic.localizedDescription) · \(display)")
        }
    }
}
