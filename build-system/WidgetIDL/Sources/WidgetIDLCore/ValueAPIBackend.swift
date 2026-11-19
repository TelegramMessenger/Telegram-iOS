// The value-API back end (M2): every lowered glue function spelled against the engine layer only (Cx, Local and
// Sources/Engine/NeutralGlue.h's wr::va helpers), so the glue runs on any engine: a member is a wr::NativeFunction, a
// constructor a wr::NativeConstructor, and the table (kValueAPIGlue, Sources/Engine/ValueAPIGlue.h) lines up with the
// neutral metadata as QuickJS's does. It names no engine's API (EmitterTests.testValueAPIGlueNamesNoEngine).

struct ValueAPIBackend: EngineBackend {
    var engine: Engine { return .valueapi }

    func emit(_ bindings: LoweredBindings, options: EmitterOptions) throws -> EngineOutput {
        var emitter = ValueAPIEmitter(bindings: bindings, options: options)
        return try emitter.run()
    }
}

private struct ValueAPIEmitter {
    let bindings: LoweredBindings
    let options: EmitterOptions
    var types: TypeMapper { return self.bindings.types }
    var model: ResolvedModel { return self.bindings.model }
    var ns: String { return self.options.tableNamespace }

    init(bindings: LoweredBindings, options: EmitterOptions) {
        self.bindings = bindings
        self.options = options
    }

    /// The function signatures: a member's and a constructor's.
    static let memberSignature = "(wr::Cx* ctx, const wr::Local& thisArg, std::span<const wr::Local> args, int)"
    static let constructorSignature = "(wr::Cx* ctx, const wr::Local& newTarget, std::span<const wr::Local> args)"

    func checkedConversion(_ type: IDLType, _ expr: String, _ info: String) -> String {
        if let e = self.types.enumName(type) {
            return "enumChecked_\(e)(\(expr), \(info))"
        }
        return expr
    }

    func enumHelpers() -> [String] {
        var lines: [String] = []
        for (name, values) in self.model.enums.sorted(by: { $0.key < $1.key }) {
            let tests = values.map { "s.equalsASCII(\(cppString($0)))" }.joined(separator: " || ")
            lines.append("[[maybe_unused]] static bool enumValid_\(name)(const wr::String& s) { return \(tests.isEmpty ? "false" : tests); }")
            lines.append("[[maybe_unused]] static bool enumValid_\(name)(const std::optional<wr::String>& s) { return !s || enumValid_\(name)(*s); }")
            lines.append("[[maybe_unused]] static wr::String enumChecked_\(name)(wr::String s, const wr::ArgInfo& info) {")
            lines.append("    if (!enumValid_\(name)(s)) throw wr::TypeError{wr::argumentMessage(info, \"is not a valid \(name) value\")};")
            lines.append("    return s;")
            lines.append("}")
            lines.append("[[maybe_unused]] static std::optional<wr::String> enumChecked_\(name)(std::optional<wr::String> s, const wr::ArgInfo& info) {")
            lines.append("    if (!enumValid_\(name)(s)) throw wr::TypeError{wr::argumentMessage(info, \"is not a valid \(name) value\")};")
            lines.append("    return s;")
            lines.append("}")
        }
        return lines
    }

    /// WebIDL's union conversion, in QuickJSBackend's order: interfaces, a callback function, a dictionary or a callback
    /// interface, a Boolean or Number value to its alternative, a string, then numbers and booleans.
    func unionConverter(_ u: LoweredUnion) throws -> String {
        let spelling = u.spelling
        let alternatives = u.alternatives
        let context = u.context
        var lines: [String] = []
        lines.append("template <> \(spelling) wr::va::Converter<\(spelling)>::from(wr::Cx* ctx, const wr::Local& v, const wr::ArgInfo& info) {")
        for alternative in alternatives {
            if case let .named(n) = alternative, self.types.interfaceNames.contains(n) {
                lines.append("    if (auto* p = wr::unwrap<\(self.types.impl(n))>(ctx, v, \(self.ns)::k\(n))) return \(spelling)(p);")
            }
        }
        for alternative in alternatives {
            if case let .named(n) = alternative, let callback = self.model.callbacks[n], !callback.isInterface {
                lines.append("    if (ctx->isFunction(v)) return \(spelling)(wr::Callback(wr::Value(v)));")
            }
        }
        for alternative in alternatives {
            if case let .named(n) = alternative, self.types.dictionaryNames.contains(n) {
                lines.append("    if (ctx->isNullish(v) || (ctx->isObject(v) && ctx->interfaceOf(v) < 0)) return \(spelling)(wr::va::Converter<\(self.ns)::\(n)>::from(ctx, v, info));")
            }
        }
        for alternative in alternatives {
            if case let .named(n) = alternative, let callback = self.model.callbacks[n], callback.isInterface {
                lines.append("    if (ctx->isObject(v)) return \(spelling)(wr::CallbackInterface(wr::Value(v)));")
            }
        }
        for alternative in alternatives {
            if case let .primitive(name) = alternative, name != "bigint" {
                let t = try self.types.cppType(alternative, context)
                let test = name == "boolean" ? "ctx->isBoolean(v)" : "ctx->isNumber(v)"
                lines.append("    if (\(test)) return \(spelling)(wr::va::Converter<\(t)>::from(ctx, v, info));")
            }
        }
        for alternative in alternatives {
            if case .string = alternative {
                let t = try self.types.cppType(alternative, context)
                lines.append("    return \(spelling)(wr::va::Converter<\(t)>::from(ctx, v, info));")
                lines.append("}")
                return lines.joined(separator: "\n")
            }
        }
        for alternative in alternatives {
            if case .primitive = alternative {
                let t = try self.types.cppType(alternative, context)
                lines.append("    return \(spelling)(wr::va::Converter<\(t)>::from(ctx, v, info));")
                lines.append("}")
                return lines.joined(separator: "\n")
            }
        }
        lines.append("    throw wr::TypeError{wr::argumentMessage(info, \"is not of any type in the union\")};")
        lines.append("}")
        return lines.joined(separator: "\n")
    }

    func defaultExpression(_ literal: Literal, _ cpp: String, _ info: String) -> String {
        switch literal {
        case let .string(s):
            if cpp.contains("optional") {
                return "std::optional<wr::String>(wr::String::fromUTF8(ctx, \(cppString(s))))"
            }
            return cpp == "wr::String" ? "wr::String::fromUTF8(ctx, \(cppString(s)))" : "\(cpp)(wr::String::fromUTF8(ctx, \(cppString(s))))"
        case let .integer(i):
            return "\(cpp)(\(i))"
        case let .decimal(d):
            return "\(cpp)(\(d))"
        case let .boolean(b):
            return b ? "true" : "false"
        case .null:
            if cpp == "wr::Value" {
                return "wr::Value(ctx->null())"
            }
            return cpp.hasPrefix("wr::OrNull<") ? "\(cpp){}" : "std::nullopt"
        case .emptyDictionary:
            return "wr::va::convert<\(cpp)>(ctx, ctx->undefined(), \(info))"
        case .emptySequence:
            return "\(cpp){}"
        }
    }

    func argumentExpressions(_ arguments: [Argument], _ interface: String, _ member: String) throws -> (required: Int, expressions: [String]) {
        var expressions: [String] = []
        var required = 0
        for (i, argument) in arguments.enumerated() {
            let t = try self.types.cppType(argument.type, "\(interface).\(member)")
            let info = WidgetIDLCore.info(interface, member, i)
            let converted = "wr::va::convert<\(t)>(ctx, args[\(i)], \(info))"
            if argument.variadic {
                expressions.append("wr::va::convertRest<\(t)>(ctx, args, \(i), \(info))")
            } else if argument.optional {
                let present = "args.size() > \(i) && !ctx->isUndefined(args[\(i)])"
                if let d = argument.defaultValue {
                    expressions.append("\(present) ? \(self.checkedConversion(argument.type, converted, info)) : \(self.defaultExpression(d, t, info))")
                } else if t.hasSuffix("*") {
                    expressions.append("\(present) ? \(converted) : nullptr")
                } else if t.hasPrefix("wr::OrNull<") || t.hasPrefix("std::optional<") {
                    expressions.append("\(present) ? \(self.checkedConversion(argument.type, converted, info)) : \(t){}")
                } else {
                    expressions.append("\(present) ? std::optional<\(t)>(\(self.checkedConversion(argument.type, converted, info))) : std::optional<\(t)>()")
                }
            } else {
                required = i + 1
                expressions.append(self.checkedConversion(argument.type, converted, info))
            }
        }
        return (required, expressions)
    }

    func returnStatement(_ call: String, _ type: IDLType) -> String {
        if type == .undefined {
            return "\(call);\n    return ctx->undefined();"
        }
        return "return wr::va::toLocal(ctx, \(call));"
    }

    func dictionaryConverter(_ dictionary: Dictionary) throws -> String {
        let ns = self.ns
        var lines = ["template <> \(ns)::\(dictionary.name) wr::va::Converter<\(ns)::\(dictionary.name)>::from(wr::Cx* ctx, const wr::Local& v, const wr::ArgInfo& info) {"]
        lines.append("    \(ns)::\(dictionary.name) result;")
        lines.append("    if (ctx->isNullish(v)) {")
        for member in dictionary.members where member.required {
            lines.append("        throw wr::TypeError{wr::argumentMessage(info, \"is missing required member \(member.name)\")};")
        }
        for member in dictionary.members {
            if let d = member.defaultValue {
                let t = try self.types.cppType(member.type, "\(dictionary.name).\(member.name)")
                lines.append("        result.\(member.name) = \(self.defaultExpression(d, t, "info"));")
            }
        }
        lines.append("        return result;")
        lines.append("    }")
        lines.append("    if (!ctx->isObject(v)) throw wr::TypeError{wr::argumentMessage(info, \"is not an object\")};")
        for member in dictionary.members {
            let t = try self.types.cppType(member.type, "\(dictionary.name).\(member.name)")
            lines.append("    {")
            lines.append("        const wr::Local m = ctx->get(v, \(cppString(member.name)));")
            let conversion = self.checkedConversion(member.type, "wr::va::convert<\(t)>(ctx, m, info)", "info")
            if self.types.isInterfacePointer(t) {
                lines.append("        if (!ctx->isUndefined(m)) { result.\(member.name) = \(conversion); result.\(member.name)_keep = wr::Value(m); }")
            } else {
                lines.append("        if (!ctx->isUndefined(m)) result.\(member.name) = \(conversion);")
            }
            if member.required {
                lines.append("        else throw wr::TypeError{wr::argumentMessage(info, \"is missing required member \(member.name)\")};")
            } else if let d = member.defaultValue {
                lines.append("        else result.\(member.name) = \(self.defaultExpression(d, t, "info"));")
            }
            lines.append("    }")
        }
        lines.append("    return result;")
        lines.append("}")
        return lines.joined(separator: "\n")
    }

    /// `self` for a member of interface `x` (an undefined or null this is the global).
    func selfLine(_ x: String, _ member: String, implType: String? = nil) -> String {
        return "auto& self = wr::va::thisAs<\(implType ?? self.types.impl(x))>(ctx, thisArg, \(self.ns)::k\(x), \(cppString(member)));"
    }

    /// A setter's value: its argument, undefined when the function is called with none.
    static let valueLine = "const wr::Local value = args.empty() ? ctx->undefined() : args[0];"

    func function(_ f: GlueFunction) throws -> String {
        let sig = ValueAPIEmitter.memberSignature
        let valueLine = ValueAPIEmitter.valueLine
        switch f {
        case let .eventHandlerGetter(fn, x, attribute, id):
            return """
            static wr::Local \(fn)\(sig) {
                \(self.selfLine(x, attribute))
                return wr::va::toLocal(ctx, wr::getEventHandler(ctx, self, ctx->tableAtom(\(id))));
            }
            """
        case let .eventHandlerSetter(fn, x, attribute, id):
            return """
            static wr::Local \(fn)\(sig) {
                \(self.selfLine(x, attribute))
                \(valueLine)
                wr::setEventHandler(ctx, self, ctx->tableAtom(\(id)), wr::Value(value));
                return ctx->undefined();
            }
            """
        case let .cssGetter(fn, x, attribute, id):
            return """
            static wr::Local \(fn)\(sig) {
                \(self.selfLine(x, attribute))
                return wr::va::toLocal(ctx, self.propertyValue(ctx, ctx->tableAtom(\(id))));
            }
            """
        case let .cssSetter(fn, x, attribute, id, t):
            return """
            static wr::Local \(fn)\(sig) {
                \(self.selfLine(x, attribute))
                \(valueLine)
                self.setPropertyValue(ctx, ctx->tableAtom(\(id)), wr::va::convert<\(t)>(ctx, value, \(info(x, attribute, 0))));
                return ctx->undefined();
            }
            """
        case let .reflectGetter(fn, x, attribute, kind, id):
            return """
            static wr::Local \(fn)\(sig) {
                \(self.selfLine(x, attribute, implType: "wr::Element"))
                return wr::va::toLocal(ctx, wr::reflect::get\(kind)(ctx, self, \(id)));
            }
            """
        case let .reflectSetter(fn, x, attribute, kind, id, t):
            return """
            static wr::Local \(fn)\(sig) {
                \(self.selfLine(x, attribute, implType: "wr::Element"))
                \(valueLine)
                wr::reflect::set\(kind)(ctx, self, \(id), wr::va::convert<\(t)>(ctx, value, \(info(x, attribute, 0))));
                return ctx->undefined();
            }
            """
        case let .getter(fn, x, attribute):
            return """
            static wr::Local \(fn)\(sig) {
                \(self.selfLine(x, attribute))
                return wr::va::toLocal(ctx, self.\(cppMemberName(attribute))(ctx));
            }
            """
        case let .putForwardsSetter(fn, getter, forward):
            return """
            static wr::Local \(fn)\(sig) {
                \(valueLine)
                const wr::Local target = \(getter)(ctx, thisArg, {}, 0);
                ctx->set(target, \(cppString(forward)), value);
                return ctx->undefined();
            }
            """
        case let .replaceableSetter(fn, x, attribute):
            return """
            static wr::Local \(fn)\(sig) {
                wr::va::thisAs<\(self.types.impl(x))>(ctx, thisArg, \(self.ns)::k\(x), \(cppString(attribute)));
                \(valueLine)
                wr::va::replaceAttribute(ctx, thisArg, \(cppString(attribute)), value);
                return ctx->undefined();
            }
            """
        case let .setter(fn, x, attribute, st, enumName):
            let assign: String
            if let e = enumName {
                assign = "auto converted = wr::va::convert<\(st)>(ctx, value, \(info(x, attribute, 0)));\n    if (!enumValid_\(e)(converted)) return ctx->undefined();\n    self.set\(upperFirst(attribute))(ctx, std::move(converted));"
            } else {
                assign = "self.set\(upperFirst(attribute))(ctx, wr::va::convert<\(st)>(ctx, value, \(info(x, attribute, 0))));"
            }
            return """
            static wr::Local \(fn)\(sig) {
                \(self.selfLine(x, attribute))
                \(valueLine)
                \(assign)
                return ctx->undefined();
            }
            """
        case let .attributeStringifier(fn, getter):
            return """
            static wr::Local \(fn)(wr::Cx* ctx, const wr::Local& thisArg, std::span<const wr::Local> args, int magic) {
                return \(getter)(ctx, thisArg, args, magic);
            }
            """
        case let .stringifier(fn, x):
            return """
            static wr::Local \(fn)\(sig) {
                \(self.selfLine(x, "toString"))
                return wr::va::toLocal(ctx, self.toString(ctx));
            }
            """
        case let .operation(fn, x, name, arguments, returnType, isStatic):
            let implType = self.types.impl(x)
            let (required, expressions) = try self.argumentExpressions(arguments, x, name)
            let receiver = isStatic ? "\(implType)::\(cppMemberName(name))" : "self.\(cppMemberName(name))"
            let call = "\(receiver)(\((["ctx"] + expressions).joined(separator: ", ")))"
            let thisLine = isStatic ? "" : "\(self.selfLine(x, name))\n    "
            return """
            static wr::Local \(fn)\(sig) {
                \(thisLine)wr::requireArguments(int(args.size()), \(required), \(cppString(x)), \(cppString(name)));
                \(self.returnStatement(call, returnType))
            }
            """
        case let .constructor(fn, x, arguments):
            let (required, expressions) = try self.argumentExpressions(arguments, x, "constructor")
            return """
            static wr::Local \(fn)\(ValueAPIEmitter.constructorSignature) {
                wr::requireArguments(int(args.size()), \(required), \(cppString(x)), "constructor");
                auto made = \(self.types.impl(x))::construct(\((["ctx"] + expressions).joined(separator: ", ")));
                return wr::va::applyNewTarget(ctx, wr::va::toLocal(ctx, made), newTarget, \(self.ns)::k\(x));
            }
            """
        case let .pairIteration(x):
            let implType = self.types.impl(x)
            return """
            static uint32_t \(x)_iterationLength(wr::Cx* ctx, const wr::Local& target) {
                auto& self = wr::va::thisAs<\(implType)>(ctx, target, \(self.ns)::k\(x), "entries");
                return self.iterationLength(ctx);
            }
            static void \(x)_iterationPair(wr::Cx* ctx, const wr::Local& target, uint32_t index, wr::Value* key, wr::Value* value) {
                auto& self = wr::va::thisAs<\(implType)>(ctx, target, \(self.ns)::k\(x), "entries");
                auto pair = self.iterationPair(ctx, index);
                *key = wr::va::toLocal(ctx, pair.first);
                *value = wr::va::toLocal(ctx, pair.second);
            }
            const wr::PairIterationHooks \(x)_pairIteration = {\(x)_iterationLength, \(x)_iterationPair};
            """
        }
    }

    mutating func run() throws -> EngineOutput {
        let ns = self.ns
        var header: [String] = [
            "// Generated by //build-system/WidgetIDL. Do not edit.",
            "#pragma once",
            "",
            "#include \"\(self.options.headerName)\"",
            "#include \"Sources/Engine/NeutralGlue.h\"",
            "#include \"Sources/Engine/ValueAPIGlue.h\"",
            "",
        ]
        for dictionary in self.model.dictionaries {
            header.append("template <> \(ns)::\(dictionary.name) wr::va::Converter<\(ns)::\(dictionary.name)>::from(wr::Cx* ctx, const wr::Local& v, const wr::ArgInfo& info);")
        }
        header.append("namespace \(ns) {")
        header.append("extern const wr::ValueAPIGlue kValueAPIGlue;")
        header.append("} // namespace \(ns)")

        var source: [String] = [
            "// Generated by //build-system/WidgetIDL. Do not edit.",
            "#include \"\(self.options.headerName(for: .valueapi))\"",
        ] + self.options.sourceIncludes.map { "#include \"\($0)\"" } + [
            "",
            "#include <optional>",
            "#include <span>",
            "#include <variant>",
            "#include <vector>",
            "",
        ]
        source.append(contentsOf: self.enumHelpers())
        for u in self.types.unions {
            source.append(try self.unionConverter(u))
        }
        for dictionary in self.model.dictionaries {
            source.append(try self.dictionaryConverter(dictionary))
        }
        source.append("namespace {")
        var interfaceGlue: [String] = []
        for interface in self.bindings.interfaces {
            let x = interface.name
            for f in interface.functions {
                source.append(try self.function(f))
            }
            source.append("const wr::ValueAPIMemberGlue \(x)_glue[] = {")
            for m in interface.members {
                source.append("    {\(m.method ?? "nullptr"), \(m.getter ?? "nullptr"), \(m.setter ?? "nullptr")},")
            }
            source.append("    {nullptr, nullptr, nullptr},")
            source.append("};")
            let exotic: String
            switch interface.exotic {
            case .none: exotic = "nullptr"
            case .indexed: exotic = "&wr::va::IndexedExoticHooks<\(self.types.impl(x))>::hooks"
            case .named: exotic = "&wr::va::NamedExoticHooks<\(self.types.impl(x))>::hooks"
            }
            interfaceGlue.append("    {\(x)_glue, \(interface.constructor ?? "nullptr"), \(exotic), \(interface.pairIterable ? "&\(x)_pairIteration" : "nullptr")},")
        }
        source.append("const wr::ValueAPIInterfaceGlue kInterfaceGlue[] = {")
        source.append(contentsOf: interfaceGlue)
        source.append("};")
        source.append("} // namespace")
        source.append("const wr::ValueAPIGlue \(ns)::kValueAPIGlue = {kInterfaceGlue};")
        return EngineOutput(header: header.joined(separator: "\n") + "\n", source: source.joined(separator: "\n") + "\n")
    }
}
