import Foundation
import Network

/// One observation point: every probe starts on the device running this instance.
@MainActor
final class LANObserver {
    struct Service {
        let id: String
        let name: String
        let type: String
        let endpoint: NWEndpoint
    }

    var servicesChanged: ((String, [Service]) -> Void)?
    var probeFinished: ((String, Double?, String?) -> Void)?
    var stateChanged: ((String, String?) -> Void)?

    private var browsers: [String: NWBrowser] = [:]
    private var services: [String: Service] = [:]
    private var activeProbes: [String: NWConnection] = [:]
    private var deadlines: [String: DispatchWorkItem] = [:]
    private var queue: [String] = []
    private var timer: Timer?

    func start() {
        guard browsers.isEmpty else { return }
        for type in ["_airplay._tcp", "_hap._tcp"] {
            let browser = NWBrowser(for: .bonjour(type: type, domain: "local."), using: .tcp)
            browsers[type] = browser
            browser.stateUpdateHandler = { [weak self, weak browser] state in
                MainActor.assumeIsolated {
                    guard let self, let browser, self.browsers[type] === browser else { return }
                    switch state {
                    case .waiting(let error), .failed(let error): self.stateChanged?(type, error.localizedDescription)
                    case .ready: self.stateChanged?(type, nil)
                    default: break
                    }
                }
            }
            browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
                MainActor.assumeIsolated {
                    guard let self, let browser, self.browsers[type] === browser else { return }
                    self.update(type, results: results)
                }
            }
            browser.start(queue: .main)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sampleNow() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        for browser in browsers.values { browser.cancel() }
        browsers.removeAll()
        services.removeAll()
        queue.removeAll()
        deadlines.values.forEach { $0.cancel() }
        deadlines.removeAll()
        activeProbes.values.forEach { $0.cancel() }
        activeProbes.removeAll()
    }

    private func update(_ type: String, results: Set<NWBrowser.Result>) {
        var observed: [String: Service] = [:]
        for result in results {
            guard case let .service(name, resolvedType, domain, _) = result.endpoint else { continue }
            // A Bonjour service may arrive on two interfaces. The service identity is interface independent.
            let id = "\(name.lowercased())|\(type)|\(domain.lowercased())"
            observed[id] = Service(id: id, name: name, type: type,
                                   endpoint: .service(name: name, type: resolvedType, domain: domain, interface: nil))
        }
        let old = Set(services.values.filter { $0.type == type }.map(\.id))
        let current = Set(observed.keys)
        for id in old.subtracting(current) {
            services.removeValue(forKey: id)
            deadlines.removeValue(forKey: id)?.cancel()
            activeProbes.removeValue(forKey: id)?.cancel()
            queue.removeAll { $0 == id }
        }
        services.merge(observed) { _, new in new }
        servicesChanged?(type, Array(observed.values))
        queue.append(contentsOf: current.subtracting(old).sorted())
        drain()
    }

    func sampleNow() {
        let scheduled = Set(queue).union(activeProbes.keys)
        queue.append(contentsOf: Set(services.keys).subtracting(scheduled).sorted())
        drain()
    }

    private func drain() {
        while activeProbes.count < 6, !queue.isEmpty {
            let id = queue.removeFirst()
            guard let service = services[id], activeProbes[id] == nil else { continue }
            let connection = NWConnection(to: service.endpoint, using: .tcp)
            activeProbes[id] = connection
            let began = DispatchTime.now().uptimeNanoseconds
            connection.stateUpdateHandler = { [weak self, weak connection] state in
                MainActor.assumeIsolated {
                    guard let self, let connection, self.activeProbes[id] === connection else { return }
                    switch state {
                    case .ready:
                        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - began) / 1_000_000
                        self.finish(id, elapsed: elapsed, failure: nil)
                    case .failed(let error):
                        self.finish(id, elapsed: nil, failure: error.localizedDescription)
                    default: break
                    }
                }
            }
            let deadline = DispatchWorkItem { [weak self, weak connection] in
                guard let self, let connection, self.activeProbes[id] === connection else { return }
                self.finish(id, elapsed: nil, failure: "No connection within 3 seconds")
            }
            deadlines[id] = deadline
            connection.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: deadline)
        }
    }

    private func finish(_ id: String, elapsed: Double?, failure: String?) {
        deadlines.removeValue(forKey: id)?.cancel()
        activeProbes.removeValue(forKey: id)?.cancel()
        if services[id] != nil { probeFinished?(id, elapsed, failure) }
        drain()
    }
}
