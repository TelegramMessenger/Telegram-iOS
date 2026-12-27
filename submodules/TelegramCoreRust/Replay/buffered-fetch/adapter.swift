typealias ResourceFetch = Fetch

enum EngineMediaResource {
    typealias Fetch = ResourceFetch
}

public struct TempBoxFile {
    let path: String
}

public protocol MediaResourceDataFetchCopyLocalItem {
}

final class TempBox {
    static let shared = TempBox()

    var directory: URL?
    var blockedFiles = Set<String>()
    var allocated: [String] = []

    func tempFile(fileName: String) -> TempBoxFile {
        allocated.append(fileName)
        let parent = blockedFiles.contains(fileName) ? directory!.appendingPathComponent("unavailable") : directory!
        return TempBoxFile(path: parent.appendingPathComponent(fileName).path)
    }
}

struct Atomic<Value> {
    let value: Value

    func with<Result>(_ body: (Value) -> Result) -> Result {
        body(value)
    }
}

struct Disposable {
}

final class Subscriber<Value, Failure> {
    private let next: (Value) -> Void
    private let error: (Failure) -> Void
    private let completed: () -> Void
    private var isTerminated = false

    init(next: @escaping (Value) -> Void, error: @escaping (Failure) -> Void, completed: @escaping () -> Void) {
        self.next = next
        self.error = error
        self.completed = completed
    }

    func putNext(_ value: Value) {
        if !isTerminated {
            next(value)
        }
    }

    func putError(_ failure: Failure) {
        if !isTerminated {
            isTerminated = true
            error(failure)
        }
    }

    func putCompletion() {
        if !isTerminated {
            isTerminated = true
            completed()
        }
    }
}

public struct Signal<Value, Failure> {
    private let generate: (Subscriber<Value, Failure>) -> Disposable

    init(_ generate: @escaping (Subscriber<Value, Failure>) -> Disposable) {
        self.generate = generate
    }

    func start(next: @escaping (Value) -> Void, error: @escaping (Failure) -> Void, completed: @escaping () -> Void) -> Disposable {
        generate(Subscriber(next: next, error: error, completed: completed))
    }
}

func run(_ x: [String: Any]) -> Any {
    let manager = FileManager.default
    let workingDirectory = URL(fileURLWithPath: manager.currentDirectoryPath, isDirectory: true)
    let directory = workingDirectory.appendingPathComponent("buffered-fetch-\(UUID().uuidString)", isDirectory: true)
    try! manager.createDirectory(at: directory, withIntermediateDirectories: false)
    let tempBox = TempBox.shared
    tempBox.directory = directory
    tempBox.blockedFiles = Set(x["blockWrites"] as? [String] ?? [])
    tempBox.allocated = []
    defer {
        try! manager.removeItem(at: directory)
        tempBox.directory = nil
    }

    let input = x["events"] as! [[String: Any]]
    var position = 0
    let inputSignal = Signal<ResourceFetch.Result, ResourceFetch.Error> { subscriber in
        for event in input {
            position += 1
            switch event["kind"] as! String {
            case "data":
                let offset = Int64(event["offset"] as! String)!
                let bytes = Data((event["bytes"] as! [Int]).map { UInt8($0) })
                let bounds = (event["range"] as! [String]).map { Int64($0)! }
                subscriber.putNext(.dataPart(resourceOffset: offset, data: bytes, range: bounds[0] ..< bounds[1], complete: event["complete"] as! Bool))
            case "reset":
                subscriber.putNext(.reset)
            case "size":
                subscriber.putNext(.resourceSizeUpdated(Int64(event["value"] as! String)!))
            case "file":
                let source = directory.appendingPathComponent("upstream-\(position)")
                try! Data((event["bytes"] as! [Int]).map { UInt8($0) }).write(to: source)
                subscriber.putNext(.moveTempFile(file: TempBoxFile(path: source.path)))
            case "error":
                subscriber.putError(.generic)
            case "complete":
                subscriber.putCompletion()
            default:
                fatalError("Unknown buffered fetch event")
            }
        }
        return Disposable()
    }

    var output: [[String: Any]] = []
    let fetch = ResourceFetch { inputSignal }
    _ = bufferedFetch(fetch.signal()).start(next: { value in
        guard case let .moveTempFile(file) = value else {
            fatalError("Unexpected buffered fetch output")
        }
        let path = URL(fileURLWithPath: file.path)
        let bytes: Any
        if let data = try? Data(contentsOf: path) {
            bytes = data.map { Int($0) }
        } else {
            bytes = NSNull()
        }
        output.append(["kind": "file", "after": position, "name": path.lastPathComponent, "bytes": bytes])
    }, error: { error in
        output.append(["kind": "error", "after": position, "value": String(describing: error)])
    }, completed: {
        output.append(["kind": "complete", "after": position])
    })
    return ["events": output, "allocated": tempBox.allocated] as [String: Any]
}
