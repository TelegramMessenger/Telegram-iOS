import Foundation
import NetworkPrimitives
import SwiftSignalKit

private func backupResults<T>(_ signals: [Signal<T, NoError>]) -> Signal<T, NoError> {
    Signal { subscriber in
        let disposables = DisposableSet()
        for signal in signals {
            disposables.add(signal.start(next: subscriber.putNext))
        }
        return disposables
    }
}

extension Network {
    func enableBackupDiscovery(arguments: NetworkInitializationArguments, phone: String?) {
        let context = self.context
        let gate = self.requestGate
        context.discover = { [weak context] in
            guard let context else { return EmptyDisposable }
            var sources = [context.resolveBackup(phone: phone)]
            #if canImport(CloudData)
            if arguments.isICloudEnabled, let cloud = makeCloudDataContext(encryptionProvider: context.encryptionProvider) {
                sources.append(cloud.get(phoneNumber: .single(phone)))
            }
            #endif
            return (backupResults(sources)
            |> filter { [weak context] data in
                guard let now = context?.globalTime() else { return false }
                return Double(data.timestamp) < now + 1200 && Double(data.expirationDate) > now - 1200
            }
            |> take(1)
            |> mapToSignal { [weak context] data -> Signal<MTDatacenterAddressListData, NoError> in
                guard let context else { return .complete() }
                let routes = data.addressList.prefix(8).enumerated().map { index, address in
                    context.backupConfig(address, factory: arguments.networkEngineFactory, gate: gate)
                    |> delay(Double(index) * 2, queue: Queue.concurrentDefaultQueue())
                }
                return backupResults(routes) |> take(1)
            }
            |> timeout(45, queue: .concurrentDefaultQueue(), alternate: .complete())).start(next: { [weak context] data in
                guard let context, let addresses = data.addressList else { return }
                for (id, list) in addresses where !list.isEmpty {
                    context.updateAddressSetForDatacenter(withId: id.intValue, addressSet: MTDatacenterAddressSet(addressList: list), forceUpdateSchemes: false)
                }
            })
        }
    }
}

private extension MTContext {
    func resolveBackup(phone: String?) -> Signal<MTBackupDatacenterData, NoError> {
        let domain = isTestingEnvironment ? "tapv3.stel.com" : apiEnvironment.accessHostOverride ?? "apv3.stel.com"
        return Signal { [weak self] subscriber in
            var components = URLComponents(string: "https://dns.google.com/resolve")
            components?.queryItems = [URLQueryItem(name: "name", value: domain), URLQueryItem(name: "type", value: "16"), URLQueryItem(name: "random_padding", value: UUID().uuidString)]
            guard let url = components?.url else { return EmptyDisposable }
            let task = URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
                defer { subscriber.putCompletion() }
                guard let self, let data, data.count <= 65536, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let answers = json["Answer"] as? [[String: Any]] else { return }
                let parts = answers.compactMap { $0["data"] as? String }.sorted { $0.count > $1.count }
                var encoded = parts.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "=\"")) }.joined()
                while encoded.count % 4 != 0 { encoded.append("=") }
                guard let bytes = Data(base64Encoded: encoded), bytes.count == 256, let result = MTIPDataDecode(self.encryptionProvider, bytes, phone ?? "") else { return }
                subscriber.putNext(result)
            }
            task.resume()
            return ActionDisposable { task.cancel() }
        }
    }

    func backupConfig(_ route: MTBackupDatacenterAddress, factory: NetworkEngineFactory, gate: NetworkRequestGate) -> Signal<MTDatacenterAddressListData, NoError> {
        Signal { [weak self] subscriber in
            guard let self, let port = UInt16(exactly: route.port), port > 0, route.datacenterId > 0 else { return EmptyDisposable }
            let id = Int(route.datacenterId)
            let environment = self.apiEnvironment.withUpdatedSocksProxySettings(self.apiEnvironment.socksProxySettings)
            environment.disableUpdates = true
            environment.datacenterAddressOverrides = [id: MTDatacenterAddress(ip: route.ip, port: port, preferForMedia: false, restrictToTcp: false, cdn: false, preferForProxy: false, secret: route.secret)]
            let context = MTContext(serialization: self.serialization, encryptionProvider: self.encryptionProvider, apiEnvironment: environment, isTestingEnvironment: self.isTestingEnvironment, useTempAuthKeys: false)
            var bytes: NSData?
            guard let parse = context.serialization.requestDatacenterAddress(with: &bytes), let bytes else { return EmptyDisposable }
            let engine = factory.makeEngine(context: context)
            engine.activate()
            let session = engine.makeSession(datacenterId: id, role: .worker(masterDatacenterId: id, isMedia: false, isCdn: false), usageCalculationInfo: nil, delegate: nil)
            let request = NetworkEngineRequest(payload: bytes as Data, name: "help.getConfig", parse: { parse($0) }, shouldContinueAfterError: { _ in false }, completed: { result in
                if case let .success(response) = result, let config = response.result as? MTDatacenterAddressListData, !config.addressList.isEmpty {
                    subscriber.putNext(config)
                }
                subscriber.putCompletion()
            })
            let disposable = gate.add(request, to: session.requestService)
            session.setPaused(false)
            return ActionDisposable {
                disposable.dispose()
                session.stop()
                engine.deactivate()
            }
        }
    }
}
