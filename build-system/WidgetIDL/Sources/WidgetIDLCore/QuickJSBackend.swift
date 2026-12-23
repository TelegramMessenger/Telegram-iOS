// The QuickJS back end: every lowered glue function spelled against QuickJS (Sources/Engine/QuickJS/Glue.h), the
// conversions of unions and dictionaries, and the function table (kQuickJSGlue), index for index with the neutral
// metadata.

struct QuickJSBackend: EngineBackend {
    var engine: Engine { return .quickjs }

    func emit(_ bindings: LoweredBindings, options: EmitterOptions) throws -> EngineOutput {
        var emitter = QuickJSEmitter(bindings: bindings, options: options)
        return try emitter.run()
    }
}

private struct QuickJSEmitter {
    let bindings: LoweredBindings
    let options: EmitterOptions
    var types: TypeMapper { return self.bindings.types }
    var model: ResolvedModel { return self.bindings.model }
    var ns: String { return self.options.tableNamespace }

    init(bindings: LoweredBindings, options: EmitterOptions) {
        self.bindings = bindings
        self.options = options
    }

    /// `expr` (a conversion of an argument of `type`), checked against the enum's values when `type` is an enum.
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

    /// A converter for one union, by WebIDL's union conversion (https://webidl.spec.whatwg.org/#es-union) for the
    /// alternatives M1a uses: interfaces first (a platform object implementing one), then a callback function (a
    /// callable value), then a dictionary (undefined, null or a non-platform object) or a callback interface (an object),
    /// then a Boolean value to a boolean alternative and a Number value to a numeric one (steps 10 and 11), then a
    /// string, then numbers and booleans.
    func unionConverter(_ u: LoweredUnion) throws -> String {
        let spelling = u.spelling
        let alternatives = u.alternatives
        let context = u.context
        var lines: [String] = []
        lines.append("template <> \(spelling) wr::Converter<\(spelling)>::from(wr::Cx* ctx, JSValueConst v, const wr::ArgInfo& info) {")
        for alternative in alternatives {
            if case let .named(n) = alternative, self.types.interfaceNames.contains(n) {
                lines.append("    if (auto* p = wr::unwrap<\(self.types.impl(n))>(ctx, v, \(self.ns)::k\(n))) return \(spelling)(p);")
            }
        }
        for alternative in alternatives {
            if case let .named(n) = alternative, let callback = self.model.callbacks[n], !callback.isInterface {
                // WebIDL union conversion: a callable value is the callback function, before any dictionary, string
                // or primitive alternative.
                lines.append("    if (JS_IsFunction(wr::qjs::raw(ctx), v)) return \(spelling)(wr::Callback(wr::qjs::dup(ctx, v)));")
            }
        }
        for alternative in alternatives {
            if case let .named(n) = alternative, self.types.dictionaryNames.contains(n) {
                lines.append("    if (JS_IsUndefined(v) || JS_IsNull(v) || (JS_IsObject(v) && !wr::qjs::isPlatformObject(ctx, v))) return \(spelling)(wr::Converter<\(self.ns)::\(n)>::from(ctx, v, info));")
            }
        }
        for alternative in alternatives {
            if case let .named(n) = alternative, let callback = self.model.callbacks[n], callback.isInterface {
                lines.append("    if (JS_IsObject(v)) return \(spelling)(wr::CallbackInterface(wr::qjs::dup(ctx, v)));")
            }
        }
        for alternative in alternatives {
            // Steps 10 and 11: a Boolean is the boolean alternative and a Number a numeric one, before any string.
            if case let .primitive(name) = alternative, name != "bigint" {
                let t = try self.types.cppType(alternative, context)
                let test = name == "boolean" ? "JS_IsBool(v)" : "JS_IsNumber(v)"
                lines.append("    if (\(test)) return \(spelling)(wr::Converter<\(t)>::from(ctx, v, info));")
            }
        }
        for alternative in alternatives {
            switch alternative {
            case .string:
                let t = try self.types.cppType(alternative, context)
                lines.append("    return \(spelling)(wr::Converter<\(t)>::from(ctx, v, info));")
                lines.append("}")
                return lines.joined(separator: "\n")
            default:
                continue
            }
        }
        for alternative in alternatives {
            if case .primitive = alternative {
                let t = try self.types.cppType(alternative, context)
                lines.append("    return \(spelling)(wr::Converter<\(t)>::from(ctx, v, info));")
                lines.append("}")
                return lines.joined(separator: "\n")
            }
        }
        lines.append("    throw wr::TypeError{wr::argumentMessage(info, \"is not of any type in the union\")};")
        lines.append("}")
        return lines.joined(separator: "\n")
    }

    /// A default value. `{}` converts undefined, as WebIDL does: a dictionary gets its member defaults, and a union
    /// holding a dictionary picks the dictionary.
    func defaultExpression(_ literal: Literal, _ cpp: String, _ info: String) -> String {
        switch literal {
        case let .string(s):
            if cpp.contains("optional") {
                return "std::optional<wr::String>(wr::String::fromUTF8(ctx, \(cppString(s))))"
            }
            // A string type of its own (wr::LegacyNullToEmptyString, wr::USVString) is constructed from the String.
            return cpp == "wr::String" ? "wr::String::fromUTF8(ctx, \(cppString(s)))" : "\(cpp)(wr::String::fromUTF8(ctx, \(cppString(s))))"
        case let .integer(i):
            return "\(cpp)(\(i))"
        case let .decimal(d):
            return "\(cpp)(\(d))"
        case let .boolean(b):
            return b ? "true" : "false"
        case .null:
            if cpp == "wr::Value" {
                // `any x = null`: the value null, not an absent optional.
                return "wr::qjs::adopt(ctx, JS_NULL)"
            }
            return cpp.hasPrefix("wr::OrNull<") ? "\(cpp){}" : "std::nullopt"
        case .emptyDictionary:
            return "wr::convert<\(cpp)>(ctx, JS_UNDEFINED, \(info))"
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
            if argument.variadic {
                expressions.append("wr::convertRest<\(t)>(ctx, argc, argv, \(i), \(info))")
            } else if argument.optional {
                let present = "argc > \(i) && !JS_IsUndefined(argv[\(i)])"
                if let d = argument.defaultValue {
                    expressions.append("\(present) ? \(self.checkedConversion(argument.type, "wr::convert<\(t)>(ctx, argv[\(i)], \(info))", info)) : \(self.defaultExpression(d, t, info))")
                } else if t.hasSuffix("*") {
                    expressions.append("\(present) ? wr::convert<\(t)>(ctx, argv[\(i)], \(info)) : nullptr")
                } else if t.hasPrefix("wr::OrNull<") || t.hasPrefix("std::optional<") {
                    expressions.append("\(present) ? \(self.checkedConversion(argument.type, "wr::convert<\(t)>(ctx, argv[\(i)], \(info))", info)) : \(t){}")
                } else {
                    // No default: the impl tells an absent argument from any value (toggleAttribute's force).
                    expressions.append("\(present) ? std::optional<\(t)>(\(self.checkedConversion(argument.type, "wr::convert<\(t)>(ctx, argv[\(i)], \(info))", info))) : std::optional<\(t)>()")
                }
            } else {
                required = i + 1
                expressions.append(self.checkedConversion(argument.type, "wr::convert<\(t)>(ctx, argv[\(i)], \(info))", info))
            }
        }
        return (required, expressions)
    }

    func returnStatement(_ call: String, _ type: IDLType) -> String {
        if type == .undefined {
            return "\(call);\n        return JS_UNDEFINED;"
        }
        return "return wr::toJS(ctx, \(call));"
    }

    func dictionaryConverter(_ dictionary: Dictionary) throws -> String {
        let ns = self.ns
        var lines = ["template <> \(ns)::\(dictionary.name) wr::Converter<\(ns)::\(dictionary.name)>::from(wr::Cx* ctx, JSValueConst v, const wr::ArgInfo& info) {"]
        lines.append("    \(ns)::\(dictionary.name) result;")
        lines.append("    if (JS_IsUndefined(v) || JS_IsNull(v)) {")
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
        lines.append("    if (!JS_IsObject(v)) throw wr::TypeError{wr::argumentMessage(info, \"is not an object\")};")
        for member in dictionary.members {
            let t = try self.types.cppType(member.type, "\(dictionary.name).\(member.name)")
            lines.append("    {")
            lines.append("        wr::Value m = wr::qjs::adopt(ctx, wr::checked(ctx, JS_GetPropertyStr(wr::qjs::raw(ctx), v, \(cppString(member.name)))));")
            let conversion = self.checkedConversion(member.type, "wr::convert<\(t)>(ctx, wr::qjs::raw(m), info)", "info")
            if self.types.isInterfacePointer(t) {
                lines.append("        if (!JS_IsUndefined(wr::qjs::raw(m))) { result.\(member.name) = \(conversion); result.\(member.name)_keep = m; }")
            } else {
                lines.append("        if (!JS_IsUndefined(wr::qjs::raw(m))) result.\(member.name) = \(conversion);")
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

    /// One glue function's definition.
    func function(_ f: GlueFunction) throws -> String {
        let ns = self.ns
        switch f {
        case let .eventHandlerGetter(fn, x, attribute, id):
            return """
            static JSValue \(fn)(JSContext* jsctx, JSValueConst thisVal) { [[maybe_unused]] wr::Cx* ctx = wr::qjs::cx(jsctx);
                return wr::glue(ctx, [&]() -> JSValue {
                    auto& self = wr::thisAs<\(self.types.impl(x))>(ctx, thisVal, \(ns)::k\(x), \(cppString(attribute)));
                    return wr::qjs::release(wr::getEventHandler(ctx, self, wr::tableAtom(ctx, \(id))));
                });
            }
            """
        case let .eventHandlerSetter(fn, x, attribute, id):
            return """
            static JSValue \(fn)(JSContext* jsctx, JSValueConst thisVal, JSValueConst value) { [[maybe_unused]] wr::Cx* ctx = wr::qjs::cx(jsctx);
                return wr::glue(ctx, [&]() -> JSValue {
                    auto& self = wr::thisAs<\(self.types.impl(x))>(ctx, thisVal, \(ns)::k\(x), \(cppString(attribute)));
                    wr::setEventHandler(ctx, self, wr::tableAtom(ctx, \(id)), wr::qjs::dup(ctx, value));
                    return JS_UNDEFINED;
                });
            }
            """
        case let .cssGetter(fn, x, attribute, id):
            return """
            static JSValue \(fn)(JSContext* jsctx, JSValueConst thisVal) { [[maybe_unused]] wr::Cx* ctx = wr::qjs::cx(jsctx);
                return wr::glue(ctx, [&]() -> JSValue {
                    auto& self = wr::thisAs<\(self.types.impl(x))>(ctx, thisVal, \(ns)::k\(x), \(cppString(attribute)));
                    return wr::toJS(ctx, self.propertyValue(ctx, wr::tableAtom(ctx, \(id))));
                });
            }
            """
        case let .cssSetter(fn, x, attribute, id, t):
            return """
            static JSValue \(fn)(JSContext* jsctx, JSValueConst thisVal, JSValueConst value) { [[maybe_unused]] wr::Cx* ctx = wr::qjs::cx(jsctx);
                return wr::glue(ctx, [&]() -> JSValue {
                    auto& self = wr::thisAs<\(self.types.impl(x))>(ctx, thisVal, \(ns)::k\(x), \(cppString(attribute)));
                    self.setPropertyValue(ctx, wr::tableAtom(ctx, \(id)), wr::convert<\(t)>(ctx, value, \(info(x, attribute, 0))));
                    return JS_UNDEFINED;
                });
            }
            """
        case let .reflectGetter(fn, x, attribute, kind, id):
            return """
            static JSValue \(fn)(JSContext* jsctx, JSValueConst thisVal) { [[maybe_unused]] wr::Cx* ctx = wr::qjs::cx(jsctx);
                return wr::glue(ctx, [&]() -> JSValue {
                    auto& self = wr::thisAs<wr::Element>(ctx, thisVal, \(ns)::k\(x), \(cppString(attribute)));
                    return wr::toJS(ctx, wr::reflect::get\(kind)(ctx, self, \(id)));
                });
            }
            """
        case let .reflectSetter(fn, x, attribute, kind, id, t):
            return """
            static JSValue \(fn)(JSContext* jsctx, JSValueConst thisVal, JSValueConst value) { [[maybe_unused]] wr::Cx* ctx = wr::qjs::cx(jsctx);
                return wr::glue(ctx, [&]() -> JSValue {
                    auto& self = wr::thisAs<wr::Element>(ctx, thisVal, \(ns)::k\(x), \(cppString(attribute)));
                    wr::reflect::set\(kind)(ctx, self, \(id), wr::convert<\(t)>(ctx, value, \(info(x, attribute, 0))));
                    return JS_UNDEFINED;
                });
            }
            """
        case let .getter(fn, x, attribute):
            return """
            static JSValue \(fn)(JSContext* jsctx, JSValueConst thisVal) { [[maybe_unused]] wr::Cx* ctx = wr::qjs::cx(jsctx);
                return wr::glue(ctx, [&]() -> JSValue {
                    auto& self = wr::thisAs<\(self.types.impl(x))>(ctx, thisVal, \(ns)::k\(x), \(cppString(attribute)));
                    return wr::toJS(ctx, self.\(cppMemberName(attribute))(ctx));
                });
            }
            """
        case let .putForwardsSetter(fn, getter, forward):
            return """
            static JSValue \(fn)(JSContext* jsctx, JSValueConst thisVal, JSValueConst value) { [[maybe_unused]] wr::Cx* ctx = wr::qjs::cx(jsctx);
                JSValue target = \(getter)(jsctx, thisVal);
                if (JS_IsException(target)) return JS_EXCEPTION;
                int status = JS_SetPropertyStr(wr::qjs::raw(ctx), target, \(cppString(forward)), JS_DupValue(wr::qjs::raw(ctx), value));
                JS_FreeValue(wr::qjs::raw(ctx), target);
                return status < 0 ? JS_EXCEPTION : JS_UNDEFINED;
            }
            """
        case let .replaceableSetter(fn, x, attribute):
            return """
            static JSValue \(fn)(JSContext* jsctx, JSValueConst thisVal, JSValueConst value) { [[maybe_unused]] wr::Cx* ctx = wr::qjs::cx(jsctx);
                return wr::glue(ctx, [&]() -> JSValue {
                    wr::thisAs<\(self.types.impl(x))>(ctx, thisVal, \(ns)::k\(x), \(cppString(attribute)));
                    wr::replaceAttribute(ctx, thisVal, \(cppString(attribute)), value);
                    return JS_UNDEFINED;
                });
            }
            """
        case let .setter(fn, x, attribute, st, enumName):
            let assign: String
            if let e = enumName {
                assign = "auto converted = wr::convert<\(st)>(ctx, value, \(info(x, attribute, 0)));\n        if (!enumValid_\(e)(converted)) return JS_UNDEFINED;\n        self.set\(upperFirst(attribute))(ctx, std::move(converted));"
            } else {
                assign = "self.set\(upperFirst(attribute))(ctx, wr::convert<\(st)>(ctx, value, \(info(x, attribute, 0))));"
            }
            return """
            static JSValue \(fn)(JSContext* jsctx, JSValueConst thisVal, JSValueConst value) { [[maybe_unused]] wr::Cx* ctx = wr::qjs::cx(jsctx);
                return wr::glue(ctx, [&]() -> JSValue {
                    auto& self = wr::thisAs<\(self.types.impl(x))>(ctx, thisVal, \(ns)::k\(x), \(cppString(attribute)));
                    \(assign)
                    return JS_UNDEFINED;
                });
            }
            """
        case let .attributeStringifier(fn, getter):
            return """
            static JSValue \(fn)(JSContext* jsctx, JSValueConst thisVal, int argc, JSValueConst* argv) { [[maybe_unused]] wr::Cx* ctx = wr::qjs::cx(jsctx);
                return \(getter)(jsctx, thisVal);
            }
            """
        case let .stringifier(fn, x):
            return """
            static JSValue \(fn)(JSContext* jsctx, JSValueConst thisVal, int argc, JSValueConst* argv) { [[maybe_unused]] wr::Cx* ctx = wr::qjs::cx(jsctx);
                return wr::glue(ctx, [&]() -> JSValue {
                    auto& self = wr::thisAs<\(self.types.impl(x))>(ctx, thisVal, \(ns)::k\(x), "toString");
                    return wr::toJS(ctx, self.toString(ctx));
                });
            }
            """
        case let .operation(fn, x, name, arguments, returnType, isStatic):
            let implType = self.types.impl(x)
            let (required, expressions) = try self.argumentExpressions(arguments, x, name)
            let receiver = isStatic ? "\(implType)::\(cppMemberName(name))" : "self.\(cppMemberName(name))"
            let call = "\(receiver)(\((["ctx"] + expressions).joined(separator: ", ")))"
            let thisLine = isStatic ? "" : "auto& self = wr::thisAs<\(implType)>(ctx, thisVal, \(ns)::k\(x), \(cppString(name)));\n        "
            return """
            static JSValue \(fn)(JSContext* jsctx, JSValueConst thisVal, int argc, JSValueConst* argv) { [[maybe_unused]] wr::Cx* ctx = wr::qjs::cx(jsctx);
                return wr::glue(ctx, [&]() -> JSValue {
                    \(thisLine)wr::requireArguments(argc, \(required), \(cppString(x)), \(cppString(name)));
                    \(self.returnStatement(call, returnType))
                });
            }
            """
        case let .constructor(fn, x, arguments):
            let (required, expressions) = try self.argumentExpressions(arguments, x, "constructor")
            return """
            static JSValue \(fn)(JSContext* jsctx, JSValueConst newTarget, int argc, JSValueConst* argv) { [[maybe_unused]] wr::Cx* ctx = wr::qjs::cx(jsctx);
                return wr::glue(ctx, [&]() -> JSValue {
                    wr::requireArguments(argc, \(required), \(cppString(x)), "constructor");
                    auto made = \(self.types.impl(x))::construct(\((["ctx"] + expressions).joined(separator: ", ")));
                    return wr::applyNewTarget(ctx, wr::qjs::release(made), newTarget, \(ns)::k\(x));
                });
            }
            """
        case let .pairIteration(x):
            let implType = self.types.impl(x)
            return """
            static uint32_t \(x)_iterationLength(wr::Cx* ctx, JSValueConst thisVal) {
                auto& self = wr::thisAs<\(implType)>(ctx, thisVal, \(ns)::k\(x), "entries");
                return self.iterationLength(ctx);
            }
            static void \(x)_iterationPair(wr::Cx* ctx, JSValueConst thisVal, uint32_t index, JSValue* key, JSValue* value) {
                auto& self = wr::thisAs<\(implType)>(ctx, thisVal, \(ns)::k\(x), "entries");
                auto pair = self.iterationPair(ctx, index);
                wr::Value k = wr::qjs::adopt(ctx, wr::toJS(ctx, pair.first));
                wr::Value v = wr::qjs::adopt(ctx, wr::toJS(ctx, pair.second));
                *key = wr::qjs::release(k);
                *value = wr::qjs::release(v);
            }
            static const wr::PairIteration \(x)_pairIteration = {\(x)_iterationLength, \(x)_iterationPair};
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
            "#include \"Sources/Engine/QuickJS/Glue.h\"",
            "",
        ]
        for dictionary in self.model.dictionaries {
            header.append("template <> \(ns)::\(dictionary.name) wr::Converter<\(ns)::\(dictionary.name)>::from(wr::Cx* ctx, JSValueConst v, const wr::ArgInfo& info);")
        }
        header.append("namespace \(ns) {")
        header.append("extern const wr::QuickJSGlue kQuickJSGlue;")
        header.append("} // namespace \(ns)")

        var source: [String] = [
            "// Generated by //build-system/WidgetIDL. Do not edit.",
            "#include \"\(self.options.headerName(for: .quickjs))\"",
        ] + self.options.sourceIncludes.map { "#include \"\($0)\"" } + [
            "",
            "#include <optional>",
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
            source.append("const wr::QuickJSMemberGlue \(x)_glue[] = {")
            for m in interface.members {
                source.append("    {\(m.method ?? "nullptr"), \(m.getter ?? "nullptr"), \(m.setter ?? "nullptr")},")
            }
            source.append("    {nullptr, nullptr, nullptr},")
            source.append("};")
            let exotic: String
            switch interface.exotic {
            case .none: exotic = "nullptr"
            case .indexed: exotic = "&wr::IndexedExotic<\(self.types.impl(x))>::methods"
            case .named: exotic = "&wr::NamedExotic<\(self.types.impl(x))>::methods"
            }
            interfaceGlue.append("    {\(x)_glue, \(interface.constructor ?? "nullptr"), \(exotic), \(interface.pairIterable ? "&\(x)_pairIteration" : "nullptr")},")
        }
        source.append("const wr::QuickJSInterfaceGlue kInterfaceGlue[] = {")
        source.append(contentsOf: interfaceGlue)
        source.append("};")
        source.append("} // namespace")
        source.append("const wr::QuickJSGlue \(ns)::kQuickJSGlue = {kInterfaceGlue};")
        return EngineOutput(header: header.joined(separator: "\n") + "\n", source: source.joined(separator: "\n") + "\n")
    }
}
