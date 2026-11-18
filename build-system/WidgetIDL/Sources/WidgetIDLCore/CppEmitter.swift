// The C++ emitter's shared half: the C++ types IDL types map to, the lowering of each interface into the members and
// glue functions every engine's back end emits, and the engine-neutral output (Generated/Bindings.h/.cpp: interface
// indices, impl declarations, dictionary structs and the table's metadata). Each engine's glue is a back end's
// (QuickJSBackend.swift), emitted from the same lowering so that its function table lines up with the metadata.

public struct EmitterOptions {
    public var implNamespace: String
    public var tableNamespace: String
    /// How the source includes the header, e.g. `Generated/Bindings.h` (relative to the package, which is on the
    /// include path through the library's `includes = ["."]`).
    public var headerName: String
    /// Headers declaring the impl classes, included by the engines' sources after their generated header.
    public var sourceIncludes: [String]
    /// The glues emitted and compiled in: QuickJS's (the default) and the value API's.
    public var engines: [Engine]

    public init(implNamespace: String, tableNamespace: String, headerName: String, sourceIncludes: [String] = [], engines: [Engine] = [.quickjs]) {
        self.implNamespace = implNamespace
        self.tableNamespace = tableNamespace
        self.headerName = headerName
        self.sourceIncludes = sourceIncludes
        self.engines = engines
    }

    /// How an engine's source includes its header: the neutral header's name with the engine's prefix on the file name
    /// (`Generated/Bindings.h` → `Generated/QuickJSBindings.h`).
    public func headerName(for engine: Engine) -> String {
        if let slash = self.headerName.lastIndex(of: "/") {
            return String(self.headerName[...slash]) + engine.filePrefix + String(self.headerName[self.headerName.index(after: slash)...])
        }
        return engine.filePrefix + self.headerName
    }
}

/// An engine the generator has a back end for.
public enum Engine: String, CaseIterable {
    case quickjs
    /// The value-API glue (ValueAPIBackend.swift): over the engine layer, for any engine.
    case valueapi

    /// The engine named on the command line (`--engine quickjs`).
    public init(named name: String) throws {
        guard let engine = Engine(rawValue: name) else {
            throw EmitError(description: "unknown engine \(name) (known: \(Engine.allCases.map(\.rawValue).joined(separator: ", ")))")
        }
        self = engine
    }

    var filePrefix: String {
        switch self {
        case .quickjs: return "QuickJS"
        case .valueapi: return "ValueAPI"
        }
    }

    var backend: EngineBackend {
        switch self {
        case .quickjs: return QuickJSBackend()
        case .valueapi: return ValueAPIBackend()
        }
    }
}

public struct EngineOutput: Equatable {
    public var header: String
    public var source: String
}

public struct EmittedBindings: Equatable {
    /// The engine-neutral header and source.
    public var header: String
    public var source: String
    /// Each engine's glue, by engine.
    public var engines: [Engine: EngineOutput]
}

/// One engine's glue: its header (the engine's conversions of the dictionaries) and its source (every member's glue
/// function and the function table, index for index with the neutral metadata).
protocol EngineBackend {
    var engine: Engine { get }
    func emit(_ bindings: LoweredBindings, options: EmitterOptions) throws -> EngineOutput
}

struct EmitError: Error, CustomStringConvertible {
    var description: String
}

func upperFirst(_ s: String) -> String {
    return s.prefix(1).uppercased() + s.dropFirst()
}

func cppString(_ s: String) -> String {
    var out = "\""
    for scalar in s.unicodeScalars {
        switch scalar {
        case "\"":
            out += "\\\""
        case "\\":
            out += "\\\\"
        case "\n":
            out += "\\n"
        default:
            if scalar.isASCII && scalar.value >= 0x20 {
                out.unicodeScalars.append(scalar)
            } else {
                for byte in String(scalar).utf8 {
                    let digits = String(byte, radix: 8)
                    out += "\\" + String(repeating: "0", count: 3 - digits.count) + digits
                }
            }
        }
    }
    return out + "\""
}

public func emitCpp(_ model: ResolvedModel, options: EmitterOptions) throws -> EmittedBindings {
    var lowering = Lowering(model: model, options: options)
    let bindings = try lowering.run()
    let neutral = try emitNeutral(bindings, options: options)
    var engines: [Engine: EngineOutput] = [:]
    for engine in options.engines {
        engines[engine] = try engine.backend.emit(bindings, options: options)
    }
    return EmittedBindings(header: neutral.header, source: neutral.source, engines: engines)
}

// MARK: - Types

/// The C++ types IDL types map to, shared by the neutral output and every back end. A union's spelling is registered
/// the first time it is met, so a back end finds every union the lowering met.
final class TypeMapper {
    let model: ResolvedModel
    let options: EmitterOptions
    let interfaceNames: Set<String>
    let dictionaryNames: Set<String>
    private(set) var unions: [LoweredUnion] = []
    private var unionNames: [String: String] = [:]

    init(model: ResolvedModel, options: EmitterOptions) {
        self.model = model
        self.options = options
        self.interfaceNames = Set(model.interfaces.map(\.name))
        self.dictionaryNames = Set(model.dictionaries.map(\.name))
    }

    func impl(_ name: String) -> String {
        return "\(self.options.implNamespace)::\(name)"
    }

    /// The enum a (possibly nullable or annotated) type names, if it does.
    func enumName(_ type: IDLType) -> String? {
        switch type {
        case let .named(n):
            return self.model.enums[n] != nil ? n : nil
        case let .nullable(inner), let .annotated(_, inner):
            return self.enumName(inner)
        default:
            return nil
        }
    }

    /// Whether a sequence appears anywhere in a type: sequences are return values only in M1a.
    func containsSequence(_ type: IDLType) -> Bool {
        switch type {
        case .sequence:
            return true
        case let .nullable(inner), let .annotated(_, inner):
            return self.containsSequence(inner)
        case let .union(alternatives):
            return alternatives.contains { self.containsSequence($0) }
        default:
            return false
        }
    }

    /// The dictionaries a type needs complete (members are held by value).
    func dictionaryDependencies(_ type: IDLType, into out: inout [String]) {
        switch type {
        case let .named(n):
            if self.dictionaryNames.contains(n) {
                out.append(n)
            }
        case let .nullable(inner), let .annotated(_, inner), let .sequence(inner):
            self.dictionaryDependencies(inner, into: &out)
        case let .union(alternatives):
            for a in alternatives {
                self.dictionaryDependencies(a, into: &out)
            }
        default:
            break
        }
    }

    /// A dictionary member's C++ type that points at a platform object without holding it: `wr::X*` or
    /// `wr::OrNull<wr::X>`.
    func isInterfacePointer(_ cpp: String) -> Bool {
        return cpp.hasSuffix("*") || cpp.hasPrefix("wr::OrNull<")
    }

    /// The C++ type an IDL type converts to. `context` names the member for errors.
    func cppType(_ type: IDLType, _ context: String) throws -> String {
        switch type {
        case let .primitive(p):
            switch p {
            case "boolean": return "bool"
            case "byte": return "int8_t"
            case "octet": return "uint8_t"
            case "short": return "int16_t"
            case "unsigned short": return "uint16_t"
            case "long": return "int32_t"
            case "unsigned long": return "uint32_t"
            case "long long": return "int64_t"
            case "unsigned long long": return "uint64_t"
            case "float", "double": return "double"
            case "unrestricted float", "unrestricted double": return "wr::Unrestricted"
            default: throw EmitError(description: "\(context): type \(p) is not supported")
            }
        case let .string(s):
            switch s {
            case "DOMString": return "wr::String"
            case "USVString": return "wr::USVString"
            default: throw EmitError(description: "\(context): type \(s) is not supported")
            }
        case .any:
            return "wr::Value"
        case .object:
            return "wr::Object"
        case .undefined:
            return "void"
        case let .named(n):
            if self.interfaceNames.contains(n) {
                return "\(self.impl(n))*"
            }
            if self.dictionaryNames.contains(n) {
                return "\(self.options.tableNamespace)::\(n)"
            }
            if self.model.enums[n] != nil {
                return "wr::String"
            }
            if let callback = self.model.callbacks[n] {
                if callback.isInterface {
                    return "wr::CallbackInterface"
                }
                if callback.extendedAttributes.has("LegacyTreatNonObjectAsNull") {
                    // WebIDL gives [LegacyTreatNonObjectAsNull] meaning only where null is a value.
                    throw EmitError(description: "\(context): [LegacyTreatNonObjectAsNull] callback \(n) is only supported nullable")
                }
                return "wr::Callback"
            }
            throw EmitError(description: "\(context): type \(n) is not supported (unknown)")
        case let .nullable(inner):
            if case let .named(n) = inner, let callback = self.model.callbacks[n], !callback.isInterface,
               callback.extendedAttributes.has("LegacyTreatNonObjectAsNull") {
                // A non-object converts to null, and any object is kept, callable or not.
                return "std::optional<wr::LegacyCallback>"
            }
            let t = try self.cppType(inner, context)
            // A nullable interface converts to wr::OrNull<Impl> (implicitly an Impl*, null allowed); a plain `Impl*`
            // argument rejects null with TypeError.
            return t.hasSuffix("*") ? "wr::OrNull<\(t.dropLast())>" : "std::optional<\(t)>"
        case let .annotated(attributes, inner):
            if attributes.has("LegacyNullToEmptyString") {
                return "wr::LegacyNullToEmptyString"
            }
            return try self.cppType(inner, context)
        case let .union(alternatives):
            let parts = try alternatives.map { try self.cppType($0, context) }
            let spelling = "std::variant<\(parts.joined(separator: ", "))>"
            if self.unionNames[spelling] == nil {
                let name = "convertUnion\(self.unions.count)"
                self.unionNames[spelling] = name
                self.unions.append(LoweredUnion(name: name, spelling: spelling, alternatives: alternatives, context: context))
            }
            return spelling
        case let .sequence(inner):
            // Returned as an array (wr::toJS of a std::vector); not accepted as an argument in M1a.
            return "std::vector<\(try self.cppType(inner, context))>"
        default:
            throw EmitError(description: "\(context): type \(type) is not supported")
        }
    }
}

// MARK: - Lowering

struct LoweredUnion {
    var name: String
    var spelling: String
    var alternatives: [IDLType]
    var context: String
}

enum MemberKind: String {
    case method = "Method"
    case attribute = "Attribute"
    case constant = "Constant"
}

/// One entry of an interface's member list: its metadata (neutral) and the names of its glue functions, which each
/// back end defines under these names.
struct MemberEntry {
    var name: String
    var kind: MemberKind
    var method: String?
    var getter: String?
    var setter: String?
    var length = 0
    var constValue: Int64 = 0
    var unscopable = false
    var isStatic = false
    var unforgeable = false
}

/// What one glue function does, for a back end to spell in its engine.
enum GlueFunction {
    /// HTML's event handler IDL attribute, by event type (`id` indexes the table's names).
    case eventHandlerGetter(fn: String, interface: String, attribute: String, id: Int)
    case eventHandlerSetter(fn: String, interface: String, attribute: String, id: Int)
    /// CSSOM's per-property attribute, read and written through the declaration block by the property's name.
    case cssGetter(fn: String, interface: String, attribute: String, id: Int)
    case cssSetter(fn: String, interface: String, attribute: String, id: Int, cppType: String)
    /// [Reflect]: `kind` is String, Boolean, Long or UnsignedLong.
    case reflectGetter(fn: String, interface: String, attribute: String, kind: String, id: Int)
    case reflectSetter(fn: String, interface: String, attribute: String, kind: String, id: Int, cppType: String)
    case getter(fn: String, interface: String, attribute: String)
    case setter(fn: String, interface: String, attribute: String, cppType: String, enumName: String?)
    /// [PutForwards=forward]: assigning the attribute assigns `forward` on the object `getter` returns.
    case putForwardsSetter(fn: String, getter: String, forward: String)
    /// [Replaceable]: assigning makes an own data property that shadows the attribute (WebIDL 3.7.6).
    case replaceableSetter(fn: String, interface: String, attribute: String)
    /// A stringifier attribute's toString: the getter's value.
    case attributeStringifier(fn: String, getter: String)
    /// A stringifier operation's toString: the impl's toString(ctx).
    case stringifier(fn: String, interface: String)
    case operation(fn: String, interface: String, name: String, arguments: [Argument], returnType: IDLType, isStatic: Bool)
    case constructor(fn: String, interface: String, arguments: [Argument])
    /// A pair iterator's adapters over the impl's iterationLength and iterationPair.
    case pairIteration(interface: String)
}

enum ExoticKind: String {
    case none = "None"
    case indexed = "Indexed"
    case named = "Named"
}

struct LoweredInterface {
    var name: String
    var parent: Int?
    var exposed: Bool
    var isGlobal: Bool
    var members: [MemberEntry]
    var functions: [GlueFunction]
    var constructor: String?
    var constructorLength: Int
    var exotic: ExoticKind
    var valueIterable: Bool
    var indexedIterator: Bool
    var pairIterable: Bool
}

struct LoweredBindings {
    var model: ResolvedModel
    var types: TypeMapper
    var interfaces: [LoweredInterface]
    /// Dictionaries in dependency order (a member's dictionary first).
    var orderedDictionaries: [Dictionary]
    /// The table's names: reflected content attributes, event handler types and CSS properties.
    var reflected: [String]
}

func info(_ interface: String, _ member: String, _ index: Int) -> String {
    return "wr::ArgInfo{\(cppString(interface)), \(cppString(member)), \(index)}"
}

struct Lowering {
    let model: ResolvedModel
    let options: EmitterOptions
    let types: TypeMapper
    var reflected: [String] = []

    init(model: ResolvedModel, options: EmitterOptions) {
        self.model = model
        self.options = options
        self.types = TypeMapper(model: model, options: options)
    }

    /// The index of `name` in the table's name list (reflected content attribute names, event handler types), added
    /// once.
    mutating func reflectedIndex(_ name: String) -> Int {
        if let i = self.reflected.firstIndex(of: name) {
            return i
        }
        self.reflected.append(name)
        return self.reflected.count - 1
    }

    /// Whether an attribute's resolved type is one of HTML's event handler types: `EventHandler`,
    /// `OnErrorEventHandler` and `OnBeforeUnloadEventHandler` are typedefs of these nullable callbacks.
    func isEventHandlerType(_ type: IDLType) -> Bool {
        guard case let .nullable(inner) = type, case let .named(n) = inner else {
            return false
        }
        return n == "EventHandlerNonNull" || n == "OnErrorEventHandlerNonNull" || n == "OnBeforeUnloadEventHandlerNonNull"
    }

    /// Checks an operation's or constructor's arguments (and registers their types); the required count.
    func checkArguments(_ arguments: [Argument], _ interface: String, _ member: String) throws -> Int {
        var required = 0
        for (i, argument) in arguments.enumerated() {
            if self.types.containsSequence(argument.type) {
                throw EmitError(description: "\(interface).\(member): sequence arguments are not supported in M1a (trim it from the IDL or extend the emitter)")
            }
            _ = try self.types.cppType(argument.type, "\(interface).\(member)")
            if !argument.variadic && !argument.optional {
                required = i + 1
            }
        }
        return required
    }

    func orderedDictionaries() throws -> [Dictionary] {
        var ordered: [Dictionary] = []
        var state: [String: Int] = [:] // 1 visiting, 2 done
        var byName: [String: Dictionary] = [:]
        for d in self.model.dictionaries { byName[d.name] = d }
        func visit(_ d: Dictionary) throws {
            if state[d.name] == 2 { return }
            if state[d.name] == 1 {
                throw EmitError(description: "dictionary \(d.name): members refer to each other in a cycle")
            }
            state[d.name] = 1
            for member in d.members {
                var deps: [String] = []
                self.types.dictionaryDependencies(member.type, into: &deps)
                for dep in deps {
                    if let next = byName[dep] { try visit(next) }
                }
            }
            state[d.name] = 2
            ordered.append(d)
        }
        for d in self.model.dictionaries { try visit(d) }
        return ordered
    }

    mutating func run() throws -> LoweredBindings {
        let ordered = try self.orderedDictionaries()
        for dictionary in ordered {
            for member in dictionary.members {
                if self.types.containsSequence(member.type) {
                    throw EmitError(description: "\(dictionary.name).\(member.name): sequence members are not supported in M1a (trim it from the IDL or extend the emitter)")
                }
                _ = try self.types.cppType(member.type, "\(dictionary.name).\(member.name)")
            }
        }
        let globals = self.model.interfaces.filter { $0.extendedAttributes.has("Global") }
        if globals.count > 1 {
            throw EmitError(description: "more than one [Global] interface: \(globals.map(\.name).joined(separator: ", "))")
        }
        var interfaces: [LoweredInterface] = []
        for interface in self.model.interfaces {
            interfaces.append(try self.lower(interface))
        }
        return LoweredBindings(model: self.model, types: self.types, interfaces: interfaces, orderedDictionaries: ordered, reflected: self.reflected)
    }

    mutating func lower(_ interface: ResolvedInterface) throws -> LoweredInterface {
        let x = interface.name
        var members: [MemberEntry] = []
        var functions: [GlueFunction] = []
        var constructor: String?
        var constructorLength = 0
        var exotic = ExoticKind.none
        var valueIterable = false
        var pairIterable: (key: IDLType, value: IDLType)?
        var stringifier: String?
        var operationNames: Set<String> = []
        /// The [CSSProperty] names given a dashed attribute already (a -webkit- property has two attributes, one alias).
        var cssAliases: Set<String> = []
        var hasIndexedGetter = false
        var stringifierUnforgeable = false
        let isGlobal = interface.extendedAttributes.has("Global")

        for member in interface.members {
            switch member {
            case let .constant(name, _, value, _):
                guard case let .integer(v) = value else {
                    throw EmitError(description: "\(x).\(name): only integer constants are supported")
                }
                members.append(MemberEntry(name: name, kind: .constant, constValue: Int64(v)))
            case let .attribute(a):
                let context = "\(x).\(a.name)"
                let getter = "\(x)_get_\(a.name)"
                var setter: String?
                let unforgeable = a.extendedAttributes.has("LegacyUnforgeable")
                var cssAlias: String?
                if self.isEventHandlerType(a.type) {
                    // HTML's event handler IDL attributes go to the runtime's event handler hooks, by event type.
                    guard !a.readonly && !a.isStatic else {
                        throw EmitError(description: "\(context): an event handler attribute must be a writable regular attribute")
                    }
                    guard a.name.hasPrefix("on") && a.name.count > 2 else {
                        throw EmitError(description: "\(context): an event handler attribute must be named on<type>")
                    }
                    let id = self.reflectedIndex(String(a.name.dropFirst(2)))
                    setter = "\(x)_set_\(a.name)"
                    functions.append(.eventHandlerGetter(fn: getter, interface: x, attribute: a.name, id: id))
                    functions.append(.eventHandlerSetter(fn: setter!, interface: x, attribute: a.name, id: id))
                } else if let css = a.extendedAttributes.first(where: { $0.name == "CSSProperty" }) {
                    // CSSOM's CSSStyleProperties: a camel-cased attribute per property, read and written through the
                    // declaration block's generic accessors by the property's name (an atom of the table).
                    guard let property = css.value, !property.isEmpty else {
                        throw EmitError(description: "\(context): [CSSProperty] needs the property's name")
                    }
                    guard !a.readonly, !a.isStatic else {
                        throw EmitError(description: "\(context): a [CSSProperty] attribute must be a writable regular attribute")
                    }
                    let id = self.reflectedIndex(property)
                    let t = try self.types.cppType(a.type, context)
                    setter = "\(x)_set_\(a.name)"
                    functions.append(.cssGetter(fn: getter, interface: x, attribute: a.name, id: id))
                    functions.append(.cssSetter(fn: setter!, interface: x, attribute: a.name, id: id, cppType: t))
                    if property.contains("-") && property != a.name && cssAliases.insert(property).inserted {
                        // The dashed attribute (`style['background-color']`): the same accessors under the property's name.
                        cssAlias = property
                    }
                } else if let reflect = a.extendedAttributes.first(where: { $0.name == "Reflect" }) {
                    let contentName = reflect.value ?? a.name.lowercased()
                    let id = self.reflectedIndex(contentName)
                    let kind: String
                    switch a.type {
                    case .string("DOMString"): kind = "String"
                    case .primitive("boolean"): kind = "Boolean"
                    case .primitive("long"): kind = "Long"
                    case .primitive("unsigned long"): kind = "UnsignedLong"
                    default: throw EmitError(description: "\(context): [Reflect] supports DOMString, boolean, long and unsigned long")
                    }
                    functions.append(.reflectGetter(fn: getter, interface: x, attribute: a.name, kind: kind, id: id))
                    if !a.readonly {
                        setter = "\(x)_set_\(a.name)"
                        let t = try self.types.cppType(a.type, context)
                        functions.append(.reflectSetter(fn: setter!, interface: x, attribute: a.name, kind: kind, id: id, cppType: t))
                    }
                } else {
                    _ = try self.types.cppType(a.type, context)
                    functions.append(.getter(fn: getter, interface: x, attribute: a.name))
                    if a.readonly, let forward = a.extendedAttributes.value("PutForwards") {
                        setter = "\(x)_set_\(a.name)"
                        functions.append(.putForwardsSetter(fn: setter!, getter: getter, forward: forward))
                    } else if a.readonly && a.extendedAttributes.has("Replaceable") {
                        setter = "\(x)_set_\(a.name)"
                        functions.append(.replaceableSetter(fn: setter!, interface: x, attribute: a.name))
                    }
                    if !a.readonly {
                        setter = "\(x)_set_\(a.name)"
                        if self.types.containsSequence(a.type) {
                            throw EmitError(description: "\(context): sequence attributes are not supported in M1a (trim it from the IDL or extend the emitter)")
                        }
                        let st = try self.types.cppType(a.type, context)
                        functions.append(.setter(fn: setter!, interface: x, attribute: a.name, cppType: st, enumName: self.types.enumName(a.type)))
                    }
                }
                if a.stringifier {
                    stringifier = "\(x)_toString"
                    stringifierUnforgeable = unforgeable
                    functions.append(.attributeStringifier(fn: "\(x)_toString", getter: getter))
                }
                let unscopable = a.extendedAttributes.has("Unscopable") || a.extendedAttributes.has("LegacyUnscopable")
                members.append(MemberEntry(name: a.name, kind: .attribute, getter: getter, setter: setter, unscopable: unscopable, isStatic: a.isStatic, unforgeable: unforgeable))
                if let alias = cssAlias {
                    members.append(MemberEntry(name: alias, kind: .attribute, getter: getter, setter: setter))
                }
            case let .operation(o):
                if o.special == .getter {
                    let isIndexed = o.arguments.first?.type == .primitive("unsigned long")
                    if isIndexed {
                        hasIndexedGetter = true
                        exotic = .indexed
                    } else if !hasIndexedGetter && !interface.members.contains(where: { if case let .operation(g) = $0 { return g.special == .getter && g.arguments.first?.type == .primitive("unsigned long") } else { return false } }) {
                        // Named properties only for an interface without an indexed getter (DOMStringMap). An
                        // interface with both (NamedNodeMap) keeps its indices; its named properties are not in M1a.
                        exotic = .named
                    }
                }
                if o.special == .setter || o.special == .deleter {
                    // Named setters and deleters are part of the NamedExotic contract.
                    if o.name == nil {
                        continue
                    }
                }
                if o.stringifier && o.name == nil {
                    stringifier = "\(x)_toString"
                    stringifierUnforgeable = o.extendedAttributes.has("LegacyUnforgeable")
                    functions.append(.stringifier(fn: "\(x)_toString", interface: x))
                    continue
                }
                guard let name = o.name else {
                    continue
                }
                guard !operationNames.contains(name) else {
                    throw EmitError(description: "\(x).\(name): overloads are not supported")
                }
                operationNames.insert(name)
                let fn = "\(x)_\(name)"
                let required = try self.checkArguments(o.arguments, x, name)
                _ = try self.types.cppType(o.returnType, "\(x).\(name)")
                functions.append(.operation(fn: fn, interface: x, name: name, arguments: o.arguments, returnType: o.returnType, isStatic: o.isStatic))
                let unscopable = o.extendedAttributes.has("Unscopable") || o.extendedAttributes.has("LegacyUnscopable")
                let unforgeable = o.extendedAttributes.has("LegacyUnforgeable")
                members.append(MemberEntry(name: name, kind: .method, method: fn, length: required, unscopable: unscopable, isStatic: o.isStatic, unforgeable: unforgeable))
            case let .constructor(arguments, _):
                guard constructor == nil else {
                    throw EmitError(description: "\(x).constructor: overloads are not supported")
                }
                constructor = "\(x)_construct"
                constructorLength = try self.checkArguments(arguments, x, "constructor")
                functions.append(.constructor(fn: "\(x)_construct", interface: x, arguments: arguments))
            case let .iterable(key, value):
                if let key = key {
                    pairIterable = (key, value)
                } else {
                    valueIterable = true
                }
            case .stringifier:
                stringifier = "\(x)_toString"
                functions.append(.stringifier(fn: "\(x)_toString", interface: x))
            }
        }
        // WebIDL "define the iteration methods": an interface that supports indexed properties (an indexed getter and
        // an integer-typed `length`) gets @@iterator, %Array.prototype.values%; a value iterator also gets entries,
        // keys, values and forEach, and needs indexed properties to iterate over.
        let integerTypes: Set<String> = ["byte", "octet", "short", "unsigned short", "long", "unsigned long", "long long", "unsigned long long"]
        let hasIntegerLength = interface.members.contains(where: {
            if case let .attribute(a) = $0, a.name == "length", !a.isStatic, case let .primitive(p) = a.type {
                return integerTypes.contains(p)
            }
            return false
        })
        let indexedIterator = hasIndexedGetter && hasIntegerLength
        if valueIterable && !indexedIterator {
            throw EmitError(description: "\(x): a value iterator needs indexed properties (an indexed getter and an integer length)")
        }
        // WebIDL: an interface that supports indexed properties has a value iterator, never a pair iterator. A pair
        // iterator's methods and iterator objects are the runtime's (Runtime::definePairIteration); the adapters
        // give it the implementation's live list.
        if let pair = pairIterable {
            if hasIndexedGetter {
                throw EmitError(description: "\(x): a pair iterator needs an interface without indexed properties")
            }
            _ = try self.types.cppType(pair.key, "\(x) iterable key")
            _ = try self.types.cppType(pair.value, "\(x) iterable value")
            functions.append(.pairIteration(interface: x))
        }
        if let stringifier = stringifier, !members.contains(where: { $0.name == "toString" }) {
            members.append(MemberEntry(name: "toString", kind: .method, method: stringifier, unforgeable: stringifierUnforgeable))
        }
        return LoweredInterface(name: x, parent: interface.parentIndex, exposed: interface.exposed, isGlobal: isGlobal, members: members,
                                functions: functions, constructor: constructor, constructorLength: constructorLength, exotic: exotic,
                                valueIterable: valueIterable, indexedIterator: indexedIterator, pairIterable: pairIterable != nil)
    }
}

// MARK: - The neutral output

func emitNeutral(_ bindings: LoweredBindings, options: EmitterOptions) throws -> EngineOutput {
    let ns = options.tableNamespace
    let types = bindings.types
    var header: [String] = [
        "// Generated by //build-system/WidgetIDL. Do not edit.",
        "#pragma once",
        "",
        "#include \"Sources/Engine/Atom.h\"",
        "#include \"Sources/Engine/Interfaces.h\"",
        "#include \"Sources/Engine/String.h\"",
        "#include \"Sources/Engine/Value.h\"",
        "#include \"Sources/Support/Callbacks.h\"",
        "",
        "namespace \(ns) {",
    ]
    for (i, interface) in bindings.model.interfaces.enumerated() {
        header.append("inline constexpr uint16_t k\(interface.name) = \(i);")
    }
    header.append("inline constexpr uint16_t kInterfaceCount = \(bindings.model.interfaces.count);")
    header.append("")
    header.append("} // namespace \(ns)")
    // Every impl type, forward-declared before the dictionaries that point to them.
    header.append("namespace \(options.implNamespace) {")
    for interface in bindings.model.interfaces {
        header.append("class \(interface.name);")
    }
    header.append("} // namespace \(options.implNamespace)")
    header.append("namespace \(ns) {")
    // Dictionaries in dependency order: a member is held by value, so its dictionary comes first.
    for dictionary in bindings.orderedDictionaries {
        header.append("struct \(dictionary.name) {")
        for member in dictionary.members {
            let t = try types.cppType(member.type, "\(dictionary.name).\(member.name)")
            if member.required || member.defaultValue != nil {
                header.append("    \(t) \(member.name){};")
            } else {
                header.append("    std::optional<\(t)> \(member.name);")
            }
            if types.isInterfacePointer(t) {
                // The pointer is not a reference: the dictionary keeps the object alive while it lives, as a
                // getter may return the object's only reference and later members run script.
                header.append("    wr::Value \(member.name)_keep;")
            }
        }
        header.append("};")
    }
    header.append("extern const wr::InterfaceTable kTable;")
    header.append("} // namespace \(ns)")
    for interface in bindings.model.interfaces {
        header.append("template <> struct wr::InterfaceIndexOf<\(types.impl(interface.name))> { static constexpr uint16_t value = \(ns)::k\(interface.name); };")
    }

    var source: [String] = [
        "// Generated by //build-system/WidgetIDL. Do not edit.",
        "#include \"\(options.headerName)\"",
        "",
    ]
    for engine in options.engines {
        source.append("namespace \(ns) {")
        source.append("extern const wr::\(engine.filePrefix)Glue k\(engine.filePrefix)Glue;")
        source.append("} // namespace \(ns)")
    }
    source.append("namespace {")
    var tableEntries: [String] = []
    for interface in bindings.interfaces {
        let x = interface.name
        source.append("const wr::MemberDef \(x)_members[] = {")
        for m in interface.members {
            source.append("    {\(cppString(m.name)), wr::MemberKind::\(m.kind.rawValue), /* setter */ \(m.setter != nil), \(m.length), \(m.constValue), \(m.unscopable), \(m.isStatic), \(m.unforgeable)},")
        }
        source.append("    {nullptr, wr::MemberKind::Method, false, 0, 0, false, false, false},")
        source.append("};")
        tableEntries.append("""
            {\(cppString(x)), /* parent */ \(interface.parent.map(String.init) ?? "-1"), /* exposed */ \(interface.exposed), /* global */ \(interface.isGlobal), \(x)_members, \(interface.members.count), /* constructor */ \(interface.constructor != nil), \(interface.constructorLength), wr::ExoticKind::\(interface.exotic.rawValue), /* valueIterable */ \(interface.valueIterable), /* indexedIterator */ \(interface.indexedIterator), /* pairIterable */ \(interface.pairIterable)},
        """)
    }
    source.append("const char* const kReflectedNames[] = {")
    source.append(contentsOf: bindings.reflected.map { "    \(cppString($0))," })
    source.append("    nullptr,")
    source.append("};")
    source.append("const wr::InterfaceInfo kInterfaces[] = {")
    source.append(contentsOf: tableEntries)
    source.append("};")
    source.append("} // namespace")
    let glues = Engine.allCases.map { options.engines.contains($0) ? "&\(ns)::k\($0.filePrefix)Glue" : "nullptr" }
    source.append("const wr::InterfaceTable \(ns)::kTable = {kInterfaces, \(ns)::kInterfaceCount, kReflectedNames, \(bindings.reflected.count), \(glues.joined(separator: ", "))};")
    return EngineOutput(header: header.joined(separator: "\n") + "\n", source: source.joined(separator: "\n") + "\n")
}

/// C++ keywords an IDL member may be named (URLSearchParams.delete): the implementation's member takes a trailing "_".
private let cppKeywords: Set<String> = ["delete", "default", "new", "class", "template", "operator", "this", "union", "register", "namespace", "typename", "private", "public", "protected", "virtual", "explicit", "friend", "mutable", "export"]

func cppMemberName(_ name: String) -> String {
    return cppKeywords.contains(name) ? name + "_" : name
}
