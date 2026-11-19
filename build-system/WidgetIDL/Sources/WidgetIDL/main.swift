import Foundation
import WidgetIDLCore

// WidgetIDL --impl-namespace NS --table-namespace NS --header-name NAME.h [--include HEADER]... [--engine ENGINE]...
//   --output-header PATH --output-source PATH [--output-ENGINE-header PATH --output-ENGINE-source PATH]... a.webidl...
// The neutral header and source, and one header and source per engine (quickjs, the default, when no --engine is
// given).
var arguments = Array(CommandLine.arguments.dropFirst())
func fail(_ message: String, _ code: Int32) -> Never {
    FileHandle.standardError.write("WidgetIDL: \(message)\n".data(using: .utf8)!)
    exit(code)
}
func takeAll(_ flag: String) -> [String] {
    var values: [String] = []
    while let i = arguments.firstIndex(of: flag), i + 1 < arguments.count {
        values.append(arguments[i + 1])
        arguments.removeSubrange(i...(i + 1))
    }
    return values
}
func take(_ flag: String) -> String {
    guard let i = arguments.firstIndex(of: flag), i + 1 < arguments.count else {
        fail("missing \(flag)", 2)
    }
    let value = arguments[i + 1]
    arguments.removeSubrange(i...(i + 1))
    return value
}
let includes = takeAll("--include")
let engineNames = takeAll("--engine")
let engines: [Engine]
do {
    engines = engineNames.isEmpty ? [.quickjs] : try engineNames.map { try Engine(named: $0) }
} catch {
    fail("\(error)", 2)
}
let implNamespace = take("--impl-namespace")
let tableNamespace = take("--table-namespace")
let headerName = take("--header-name")
let headerPath = take("--output-header")
let sourcePath = take("--output-source")
let enginePaths = engines.map { (header: take("--output-\($0.rawValue)-header"), source: take("--output-\($0.rawValue)-source")) }
do {
    let files = try arguments.map { path in
        try parseIDL(try String(contentsOfFile: path, encoding: .utf8), file: path)
    }
    let options = EmitterOptions(implNamespace: implNamespace, tableNamespace: tableNamespace, headerName: headerName, sourceIncludes: includes, engines: engines)
    let output = try emitCpp(try resolve(files), options: options)
    try output.header.write(toFile: headerPath, atomically: true, encoding: .utf8)
    try output.source.write(toFile: sourcePath, atomically: true, encoding: .utf8)
    for (engine, paths) in zip(engines, enginePaths) {
        guard let glue = output.engines[engine] else {
            fail("no output for engine \(engine.rawValue)", 1)
        }
        try glue.header.write(toFile: paths.header, atomically: true, encoding: .utf8)
        try glue.source.write(toFile: paths.source, atomically: true, encoding: .utf8)
    }
} catch {
    fail("\(error)", 1)
}
