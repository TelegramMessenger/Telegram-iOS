import Foundation

enum GenericFunctionGenerator {
    static func generate(schema: String, apiPrefix: String) throws -> String {
        guard let section = schema.components(separatedBy: "---functions---").last else { return "" }
        var output = ""
        for line in section.components(separatedBy: "\n") where line.contains("{X:Type}") {
            let normalized = line.replacingOccurrences(of: "{X:Type}", with: "")
                .replacingOccurrences(of: "!X", with: "bytes")
                .replacingOccurrences(of: "= X;", with: "= Bool;")
            guard case let .flat(_, functions) = try DescriptionParser.parse(data: "---functions---\n" + normalized),
                  let function = functions.first, let id = function.explicitId else {
                throw DescriptionParser.SchemaParsingError(text: "Invalid generic function: \(line)")
            }
            let queryType = "(FunctionDescription, Buffer, DeserializeFunctionResponse<T>)"
            var parameters: [String] = []
            var writes: [String] = []
            var descriptions: [String] = []
            for argument in function.arguments {
                let name = argument.name.camelCasedAndEscaped
                let wireName = argument.name
                if wireName == "query" {
                    parameters.append("\(name): \(queryType)")
                    writes.append("        _tlBuffer.appendBuffer(\(name).1)")
                    descriptions.append("(\"query\", ConstructorParameterDescription(\(name).0.name))")
                    continue
                }
                let swiftType: String
                let write: String
                switch argument.type {
                case let .type(type):
                    switch type.value {
                    case "#", "int":
                        swiftType = "Int32"
                        write = "_tlBuffer.appendInt32(\(name))"
                    case "long":
                        swiftType = "Int64"
                        write = "_tlBuffer.appendInt64(\(name))"
                    case "string":
                        swiftType = "String"
                        write = "serializeString(\(name), buffer: _tlBuffer, boxed: false)"
                    default:
                        swiftType = "\(apiPrefix).\(type.description)"
                        write = "\(name)\(argument.condition == nil ? "" : "!").serialize(_tlBuffer, true)"
                    }
                case let .generic(type, element) where type == "Vector" && element.value == "long":
                    swiftType = "[Int64]"
                    write = "_tlBuffer.appendInt32(481674261)\n        _tlBuffer.appendInt32(Int32(\(name).count))\n        for _tlValue in \(name) { _tlBuffer.appendInt64(_tlValue) }"
                default:
                    throw DescriptionParser.SchemaParsingError(text: "Unsupported generic argument: \(line)")
                }
                parameters.append("\(name): \(swiftType)\(argument.condition == nil ? "" : "?")")
                if let condition = argument.condition {
                    let flag = condition.fieldName.camelCasedAndEscaped
                    writes.append("        if (\(flag) & (1 << \(condition.bitIndex))) != 0 {\n            \(write)\n        }")
                } else {
                    writes.append("        \(write)")
                }
                descriptions.append("(\"\(wireName)\", ConstructorParameterDescription(\(name)))")
            }
            let namespace = function.name.namespace.map { "." + $0 } ?? ""
            output += """

            public extension \(apiPrefix).functions\(namespace) {
                static func \(function.name.value)<T>(\(parameters.joined(separator: ", "))) -> \(queryType) {
                    let _tlBuffer = Buffer()
                    _tlBuffer.appendInt32(Int32(bitPattern: \(id)))
            \(writes.joined(separator: "\n"))
                    return (FunctionDescription(name: "\(function.name.description)", parameters: [\(descriptions.joined(separator: ", "))]), _tlBuffer, query.2)
                }
            }

            """
        }
        return output
    }
}
