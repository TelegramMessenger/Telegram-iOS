// The script JSCCx runs in a new realm before any widget script: it takes the built-ins the backend calls (so a widget
// that replaces one changes nothing of ours), gives the backend the operations JSC's C API lacks (defining a property
// with attributes, brand checks, a clone of a built-in), and installs DOMException, which QuickJS has and JSC does not
// (its shape is QuickJS's: getters for name, message and code on a prototype inheriting Error.prototype, the legacy
// codes as constants, callable without `new`), and removes WebAssembly, which the sandbox leaves out.
//
// The helpers run while widget script may have tampered with every built-in, so they use only what the closure took:
// descriptors have a null prototype (an inherited `get` cannot turn one into an accessor), calls go through the taken
// Reflect.apply, and no helper spreads, iterates or sets an element of an array (each would reach a method a widget can
// replace).
#include "Sources/Engine/JSC/JSCCx.h"

namespace wr::jsc {

// The object it returns has one property per JSCCx::Realm, named as the enumerator is (takeRealm reads each by name).
extern const char* const kRealmScript = R"JS((function () {
"use strict";
// What the sandbox leaves out (widget-sandbox's probe, corpus 11-live-scripts/18-pixel-bare): JSC's realm has
// WebAssembly, an interpreter no widget is given. Its global is the only way to it, and nothing here keeps it.
delete globalThis.WebAssembly;
const O = Object, R = Reflect;
const apply = R.apply, construct = R.construct, defineProperty = O.defineProperty, getOwnPropertyDescriptor = O.getOwnPropertyDescriptor;
const deleteProperty = R.deleteProperty;
const getPrototypeOf = O.getPrototypeOf, setPrototypeOf = O.setPrototypeOf, create = O.create, freeze = O.freeze;
const hasOwnProperty = O.prototype.hasOwnProperty, objectToString = O.prototype.toString;
const ErrorCtor = Error, TypeErrorCtor = TypeError, WeakMapCtor = WeakMap;
const getter = (o, name) => getOwnPropertyDescriptor(o, name).get;
const brand = (f, v) => { try { apply(f, v, []); return true; } catch (e) { return false; } };

const mapSize = getter(Map.prototype, "size"), setSize = getter(Set.prototype, "size");
const weakMapHas = WeakMap.prototype.has, weakSetHas = WeakSet.prototype.has;
const weakRefDeref = typeof WeakRef === "function" ? WeakRef.prototype.deref : undefined;
const finalizationRegistryUnregister = typeof FinalizationRegistry === "function" ? FinalizationRegistry.prototype.unregister : undefined;
const DateCtor = Date, dateGetTime = Date.prototype.getTime;
const RegExpCtor = RegExp, regExpPrototype = RegExp.prototype, regExpSource = getter(RegExp.prototype, "source");
const regExpFlags = [];
{
    const names = ["hasIndices", "global", "ignoreCase", "multiline", "dotAll", "unicode", "unicodeSets", "sticky"];
    const letters = ["d", "g", "i", "m", "s", "u", "v", "y"];
    for (let i = 0; i < names.length; i++) {
        const d = getOwnPropertyDescriptor(RegExp.prototype, names[i]);
        if (d !== undefined && typeof d.get === "function") {
            defineProperty(regExpFlags, regExpFlags.length, {__proto__: null, value: [d.get, letters[i]], writable: true, enumerable: true, configurable: true});
        }
    }
}
const ObjectCtor = Object;
const wrappers = [Boolean.prototype.valueOf, Number.prototype.valueOf, String.prototype.valueOf, Symbol.prototype.valueOf];
if (typeof BigInt === "function") {
    defineProperty(wrappers, wrappers.length, {__proto__: null, value: BigInt.prototype.valueOf, writable: true, enumerable: true, configurable: true});
}
const errorIsError = typeof ErrorCtor.isError === "function" ? ErrorCtor.isError : undefined;
const isError = errorIsError !== undefined ? (v) => errorIsError(v) : (v) => apply(objectToString, v, []) === "[object Error]";
const dataViewBuffer = getter(DataView.prototype, "buffer");
const promisePrototype = Promise.prototype, promiseThen = Promise.prototype.then;
// Objects whose internal slots no side-effect-free brand check reads: known by their prototype.
const slotPrototypes = [promisePrototype,
    getPrototypeOf([][Symbol.iterator]()), getPrototypeOf(new Map()[Symbol.iterator]()), getPrototypeOf(new Set()[Symbol.iterator]()),
    getPrototypeOf(""[Symbol.iterator]()), getPrototypeOf(/a/[Symbol.matchAll]("")),
    getPrototypeOf(function* () {}).prototype, getPrototypeOf(async function* () {}).prototype];
const isPromise = (v) => {
    for (let p = getPrototypeOf(v); p !== null; p = getPrototypeOf(p)) {
        if (p === promisePrototype) {
            return true;
        }
    }
    return false;
};
const NOT_CLONEABLE = freeze({__proto__: null});
const NO_PROPERTY = freeze({__proto__: null});

// DOMException (QuickJS's built-in, js_domexception_*).
const codeNames = ["IndexSizeError", null, "HierarchyRequestError", "WrongDocumentError", "InvalidCharacterError", null,
    "NoModificationAllowedError", "NotFoundError", "NotSupportedError", "InUseAttributeError", "InvalidStateError", "SyntaxError",
    "InvalidModificationError", "NamespaceError", "InvalidAccessError", null, "TypeMismatchError", "SecurityError", "NetworkError",
    "AbortError", "URLMismatchError", "QuotaExceededError", "TimeoutError", "InvalidNodeTypeError", "DataCloneError"];
const constantNames = ["INDEX_SIZE_ERR", "DOMSTRING_SIZE_ERR", "HIERARCHY_REQUEST_ERR", "WRONG_DOCUMENT_ERR", "INVALID_CHARACTER_ERR",
    "NO_DATA_ALLOWED_ERR", "NO_MODIFICATION_ALLOWED_ERR", "NOT_FOUND_ERR", "NOT_SUPPORTED_ERR", "INUSE_ATTRIBUTE_ERR",
    "INVALID_STATE_ERR", "SYNTAX_ERR", "INVALID_MODIFICATION_ERR", "NAMESPACE_ERR", "INVALID_ACCESS_ERR", "VALIDATION_ERR",
    "TYPE_MISMATCH_ERR", "SECURITY_ERR", "NETWORK_ERR", "ABORT_ERR", "URL_MISMATCH_ERR", "QUOTA_EXCEEDED_ERR", "TIMEOUT_ERR",
    "INVALID_NODE_TYPE_ERR", "DATA_CLONE_ERR"];
const exceptionData = new WeakMapCtor();
const weakMapGet = WeakMap.prototype.get, weakMapSet = WeakMap.prototype.set;
const dataOf = (self) => {
    const d = apply(weakMapGet, exceptionData, [self]);
    if (d === undefined) {
        throw new TypeErrorCtor("DOMException object expected");
    }
    return d;
};
const DOMException = function DOMException(message, name) {
    const self = construct(ErrorCtor, [], new.target === undefined ? DOMException : new.target);
    const m = message === undefined ? "" : `${message}`;
    const n = name === undefined ? "Error" : `${name}`;
    apply(weakMapSet, exceptionData, [self, {__proto__: null, name: n, message: m, code: -1}]);
    return self;
};
const domExceptionPrototype = create(ErrorCtor.prototype);
// Accessors made as a getter in an object literal is: named "get name", as QuickJS's are.
const domExceptionAccessors = {
    get name() { return dataOf(this).name; },
    get message() { return dataOf(this).message; },
    get code() {
        const d = dataOf(this);
        if (d.code === -1) {
            let code = 0;
            for (let i = 0; i < codeNames.length; i++) {
                if (codeNames[i] === d.name) {
                    code = i + 1;
                    break;
                }
            }
            d.code = code;
        }
        return d.code;
    },
};
for (const name of ["name", "message", "code"]) {
    defineProperty(domExceptionPrototype, name, {__proto__: null, get: getOwnPropertyDescriptor(domExceptionAccessors, name).get, enumerable: true, configurable: true});
}
defineProperty(domExceptionPrototype, Symbol.toStringTag, {__proto__: null, value: "DOMException", writable: false, enumerable: false, configurable: true});
defineProperty(DOMException, "length", {__proto__: null, value: 0, writable: false, enumerable: false, configurable: true});
defineProperty(DOMException, "prototype", {__proto__: null, value: domExceptionPrototype, writable: false, enumerable: false, configurable: false});
defineProperty(domExceptionPrototype, "constructor", {__proto__: null, value: DOMException, writable: true, enumerable: false, configurable: true});
for (let i = 0; i < constantNames.length; i++) {
    defineProperty(domExceptionPrototype, constantNames[i], {__proto__: null, value: i + 1, writable: false, enumerable: true, configurable: false});
    defineProperty(DOMException, constantNames[i], {__proto__: null, value: i + 1, writable: false, enumerable: true, configurable: false});
}
defineProperty(globalThis, "DOMException", {__proto__: null, value: DOMException, writable: true, enumerable: false, configurable: true});

const ProxyCtor = Proxy;
const reflectGet = R.get, reflectSet = R.set, reflectHas = R.has, reflectDefine = R.defineProperty, reflectDelete = R.deleteProperty;
const reflectOwnKeys = R.ownKeys, reflectDescriptor = R.getOwnPropertyDescriptor;
// A named exotic object (WebIDL 3.9, DOMStringMap's [LegacyOverrideBuiltIns]) is a Proxy over its platform object: JSC's
// class callbacks would describe a named property as neither enumerable nor writable, so Object.entries and spread
// would miss them. The natives read the target's payload; `proxyOf` answers whether a receiver is the map itself.
const proxyOf = new WeakMapCtor();
// The proxies MakeProxy made (named exotic platform objects): platform objects to IsOrdinary, never a widget's own.
const madeProxies = new WeakSet();
const weakSetAdd = WeakSet.prototype.add;
const makeNamedHandler = (value, setNamed, deleteNamed, names) => ({
    __proto__: null,
    getOwnPropertyDescriptor(t, k) {
        if (typeof k === "string") {
            const v = value(t, k);
            if (v !== NO_PROPERTY) {
                return {__proto__: null, value: v, writable: true, enumerable: true, configurable: true};
            }
        }
        return reflectDescriptor(t, k);
    },
    get(t, k, r) {
        if (typeof k === "string") {
            const v = value(t, k);
            if (v !== NO_PROPERTY) {
                return v;
            }
        }
        return reflectGet(t, k, r);
    },
    has(t, k) {
        return (typeof k === "string" && value(t, k) !== NO_PROPERTY) || reflectHas(t, k);
    },
    set(t, k, v, r) {
        if (typeof k === "string" && apply(weakMapGet, proxyOf, [t]) === r) {
            setNamed(t, k, v);
            return true;
        }
        return reflectSet(t, k, v, r);
    },
    defineProperty(t, k, d) {
        if (typeof k === "string") {
            // WebIDL: only a data descriptor invokes the setter; anything else is refused.
            if (apply(hasOwnProperty, d, ["get"]) || apply(hasOwnProperty, d, ["set"]) ||
                !(apply(hasOwnProperty, d, ["value"]) || apply(hasOwnProperty, d, ["writable"]))) {
                return false;
            }
            setNamed(t, k, d.value);
            return true;
        }
        return reflectDefine(t, k, d);
    },
    deleteProperty(t, k) {
        if (typeof k === "string" && value(t, k) !== NO_PROPERTY) {
            deleteNamed(t, k);
            return true;
        }
        return reflectDelete(t, k);
    },
    ownKeys(t) {
        const out = names(t);
        const own = reflectOwnKeys(t);
        for (let i = 0; i < own.length; i++) {
            defineProperty(out, out.length, {__proto__: null, value: own[i], writable: true, enumerable: true, configurable: true});
        }
        return out;
    },
    preventExtensions() {
        return false;
    },
});
// A promise fulfilled before any widget script, its own `constructor` undefined: `then` on it takes %Promise% as the
// species without reading Promise[@@species] or a constructor a widget redefined (QueueJob).
const PromiseCtor = Promise;
const resolvedForJobs = new PromiseCtor((resolve) => resolve());
defineProperty(resolvedForJobs, "constructor", {__proto__: null, value: undefined, writable: false, enumerable: false, configurable: false});
// An owner's edges (JSCHeap): a Map in a private field of the owner's object, which a collection traces with it and no
// script can see. A class whose base returns its argument installs the field on that object. An object that cannot take
// one (the global's proxy) keeps its Map in a WeakMap instead.
class EdgesBase {
    constructor(o) {
        return o;
    }
}
class EdgesStamp extends EdgesBase {
    #edges;
    constructor(o, map) {
        super(o);
        this.#edges = map;
    }
}
const fallbackEdges = new WeakMapCtor();
const bind = Function.prototype.bind;
const boundTargets = new WeakMapCtor();
const MathObject = Math;
const dataViewGetters = [dataViewBuffer, getter(DataView.prototype, "byteOffset"), getter(DataView.prototype, "byteLength")];
const realm = {
    __proto__: null,
    DefineData: function (o, key, value, flags) {
        defineProperty(o, key, {__proto__: null, value: value, writable: (flags & 1) !== 0, enumerable: (flags & 2) !== 0, configurable: (flags & 4) !== 0});
    },
    DefineAccessor: function (o, key, get, set, flags) {
        defineProperty(o, key, {__proto__: null, get: get, set: set, enumerable: (flags & 2) !== 0, configurable: (flags & 4) !== 0});
    },
    // DefineLazy: an accessor that replaces itself with the data property `make` makes, on the first read or write.
    DefineLazy: function (o, name, make) {
        const replace = (value) => defineProperty(o, name, {__proto__: null, value: value, writable: true, enumerable: false, configurable: true});
        defineProperty(o, name, {__proto__: null, enumerable: false, configurable: true,
            get: function () { const value = make(); replace(value); return value; },
            set: function (value) { replace(value); }});
    },
    // MakeConstructor: what script constructs reaches `construct` with its new target and the arguments object. The
    // interface object is the wrapper bound: a bound function has no `prototype` of its own (WebIDL's links come
    // after), shows as native code, and passes a subclass's new target through (its own becomes the wrapper's).
    MakeConstructor: function (construct, name, length) {
        const C = function () {
            if (new.target === undefined) {
                throw new TypeErrorCtor("Constructor requires 'new'");
            }
            return construct(new.target, arguments);
        };
        const bound = apply(bind, C, [undefined]);
        apply(weakMapSet, boundTargets, [bound, C]);
        defineProperty(bound, "name", {__proto__: null, value: name, writable: false, enumerable: false, configurable: true});
        defineProperty(bound, "length", {__proto__: null, value: length, writable: false, enumerable: false, configurable: true});
        return bound;
    },
    // OwnDataProperty: the value of an own data property, or NO_PROPERTY.
    OwnDataProperty: function (o, key) {
        const d = getOwnPropertyDescriptor(o, key);
        return d === undefined || !apply(hasOwnProperty, d, ["value"]) ? NO_PROPERTY : d.value;
    },
    IsMap: (v) => brand(mapSize, v),
    IsSet: (v) => brand(setSize, v),
    IsError: isError,
    IsDataView: (v) => brand(dataViewBuffer, v),
    // IsOrdinary: an object the backend found to be no function, array, typed array, buffer, date or platform object.
    IsOrdinary: function (v) {
        if (apply(weakSetHas, madeProxies, [v])) {
            return false;
        }
        if (brand(mapSize, v) || brand(setSize, v) || brand(weakMapHas, v) || brand(weakSetHas, v) || brand(dateGetTime, v) || isError(v) ||
            brand(dataViewBuffer, v) || (weakRefDeref !== undefined && brand(weakRefDeref, v)) ||
            (finalizationRegistryUnregister !== undefined && brand(finalizationRegistryUnregister, v)) ||
            (v !== regExpPrototype && brand(regExpSource, v))) {
            return false;
        }
        for (let i = 0; i < wrappers.length; i++) {
            if (brand(wrappers[i], v)) {
                return false;
            }
        }
        const p = getPrototypeOf(v);
        for (let i = 0; i < slotPrototypes.length; i++) {
            if (p === slotPrototypes[i]) {
                return false;
            }
        }
        return !isPromise(v) && apply(objectToString, v, []) !== "[object Arguments]";
    },
    IsPromise: isPromise,
    // CloneBuiltin: a copy of a Date, a RegExp or a primitive wrapper read from its internal slots, or NOT_CLONEABLE.
    CloneBuiltin: function (v) {
        if (brand(dateGetTime, v)) {
            return new DateCtor(apply(dateGetTime, v, []));
        }
        if (v !== regExpPrototype && brand(regExpSource, v)) {
            let flags = "";
            for (let i = 0; i < regExpFlags.length; i++) {
                if (apply(regExpFlags[i][0], v, [])) {
                    flags += regExpFlags[i][1];
                }
            }
            return new RegExpCtor(apply(regExpSource, v, []), flags);
        }
        for (let i = 0; i < wrappers.length; i++) {
            if (brand(wrappers[i], v)) {
                return ObjectCtor(apply(wrappers[i], v, []));
            }
        }
        return NOT_CLONEABLE;
    },
    // CallWithThis: a call with any `this` (JSC's C API takes only an object).
    CallWithThis: function (f, self, args) {
        return apply(f, self, args);
    },
    GetPrototypeOf: getPrototypeOf,
    SetPrototypeOf: setPrototypeOf,
    Freeze: freeze,
    OwnKeys: R.ownKeys,
    PropertyIsEnumerable: O.prototype.propertyIsEnumerable,
    PromiseThen: promiseThen,
    MapConstructor: Map,
    MapSet: Map.prototype.set,
    MapDelete: Map.prototype.delete,
    WeakMapConstructor: WeakMapCtor,
    WeakMapSet: weakMapSet,
    ArrayBufferConstructor: ArrayBuffer,
    DataViewBuffer: dataViewGetters[0],
    DataViewByteOffset: dataViewGetters[1],
    DataViewByteLength: dataViewGetters[2],
    FunctionPrototype: Function.prototype,
    NotCloneable: NOT_CLONEABLE,
    NoProperty: NO_PROPERTY,
    ErrorConstructor: ErrorCtor,
    TypeErrorConstructor: TypeErrorCtor,
    RangeErrorConstructor: RangeError,
    SyntaxErrorConstructor: SyntaxError,
    ReferenceErrorConstructor: ReferenceError,
    DOMExceptionConstructor: DOMException,
    SymbolIterator: Symbol.iterator,
    SymbolToStringTag: Symbol.toStringTag,
    SymbolUnscopables: Symbol.unscopables,
    // LinkConstructor: WebIDL's constructor.prototype and (`back`) prototype.constructor; a bound interface object's
    // wrapper gets the same prototype, which `instanceof` and its constructions read.
    LinkConstructor: function (constructor, prototype, back) {
        defineProperty(constructor, "prototype", {__proto__: null, value: prototype, writable: false, enumerable: false, configurable: false});
        const wrapper = apply(weakMapGet, boundTargets, [constructor]);
        if (wrapper !== undefined) {
            defineProperty(wrapper, "prototype", {__proto__: null, value: prototype, writable: false, enumerable: false, configurable: false});
        }
        if (back) {
            defineProperty(prototype, "constructor", {__proto__: null, value: constructor, writable: true, enumerable: false, configurable: true});
        }
    },
    // SeedRandom(random): Math.random as the backend's seeded `random`, for tests and a pinned self-test only:
    // production keeps JSC's own (spec D5).
    SeedRandom: function (random) {
        defineProperty(MathObject, "random", {__proto__: null, value: random, writable: true, enumerable: false, configurable: true});
    },
    // IterResult: { value, done } as data properties, so a widget's Object.prototype setters see nothing.
    IterResult: function (value, done) {
        return {value: value, done: done};
    },
    // MakeNamedHandler(value, setNamed, deleteNamed, names): the traps every named exotic object shares.
    MakeNamedHandler: makeNamedHandler,
    // MakeProxy(target, handler)
    MakeProxy: function (target, handler) {
        const proxy = new ProxyCtor(target, handler);
        apply(weakMapSet, proxyOf, [target, proxy]);
        apply(weakSetAdd, madeProxies, [proxy]);
        return proxy;
    },
    // QueueJob(job): a microtask, through the realm's own then on a promise no widget can reach.
    QueueJob: function (job) {
        apply(promiseThen, resolvedForJobs, [job]);
    },
    // ArrayBufferDetached: ArrayBuffer.prototype.detached's getter (ES2024), or undefined where JSC has none.
    ArrayBufferDetached: (getOwnPropertyDescriptor(ArrayBuffer.prototype, "detached") || {}).get,
    // PinDate(now): the global Date over `now`, the host's wall clock: tests and a pinned self-test only (spec D5).
    PinDate: function (now) {
        const RealDate = DateCtor;
        const Pinned = function Date(a, b, c, d, e, f, g) {
            if (new.target === undefined) {
                return apply(RealDate.prototype.toString, construct(RealDate, [now()]), []);
            }
            return construct(RealDate, arguments.length === 0 ? [now()] : arguments, new.target);
        };
        defineProperty(Pinned, "prototype", {__proto__: null, value: RealDate.prototype, writable: false, enumerable: false, configurable: false});
        defineProperty(Pinned, "now", {__proto__: null, value: function now_() { return now(); }, writable: true, enumerable: false, configurable: true});
        defineProperty(Pinned, "UTC", {__proto__: null, value: RealDate.UTC, writable: true, enumerable: false, configurable: true});
        defineProperty(Pinned, "parse", {__proto__: null, value: RealDate.parse, writable: true, enumerable: false, configurable: true});
        defineProperty(RealDate.prototype, "constructor", {__proto__: null, value: Pinned, writable: true, enumerable: false, configurable: true});
        defineProperty(globalThis, "Date", {__proto__: null, value: Pinned, writable: true, enumerable: false, configurable: true});
    },
    // ToNumber(object): ECMA-262 ToNumber, a BigInt from its ToPrimitive a TypeError (JSC's API converts it).
    ToNumber: (v) => +v,
    // MarkHandled(promise, drop): a reaction that marks a host promise handled, as QuickJS's JS_PromiseMarkAsHandled does
    // without running script. `then` reads the promise's `constructor` (SpeciesConstructor), which a widget can redefine
    // on Promise.prototype, with @@species: an own `constructor` of undefined for the call makes it take the intrinsic
    // Promise. What the promise had of its own is put back; one that cannot take it (non-extensible, a fixed own
    // property) is left unmarked rather than read.
    MarkHandled: function (promise, drop) {
        const own = getOwnPropertyDescriptor(promise, "constructor");
        try {
            defineProperty(promise, "constructor", {__proto__: null, value: undefined, writable: true, enumerable: false, configurable: true});
        } catch (e) {
            return;
        }
        apply(promiseThen, promise, [undefined, drop]);
        if (own === undefined) {
            deleteProperty(promise, "constructor");
        } else {
            // A descriptor inherits Object.prototype, whose `get` and `set` a widget can define: without a prototype,
            // defineProperty reads only its own fields.
            setPrototypeOf(own, null);
            defineProperty(promise, "constructor", own);
        }
    },
    // AttachEdges(owner, map)
    AttachEdges: function (owner, map) {
        try {
            new EdgesStamp(owner, map);
        } catch (e) {
            apply(weakMapSet, fallbackEdges, [owner, map]);
        }
    },
};
return realm;
})())JS";

} // namespace wr::jsc
