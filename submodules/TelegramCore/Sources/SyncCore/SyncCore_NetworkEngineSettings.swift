import Postbox

public struct NetworkEngineSettings: Codable, Equatable {
    public var engine: NetworkEngineKind
    
    /// Rust on every platform (iOS since 2026-11-24, the owner); a stored choice (Debug Settings) keeps winning, and the
    /// server's `mtproto_engine_rust_disabled`, the crash-loop fallback and a factory that declines still run MtProtoKit.
    public static var defaultSettings: NetworkEngineSettings {
        return NetworkEngineSettings(engine: .rust)
    }
    
    public init(engine: NetworkEngineKind) {
        self.engine = engine
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        
        let rawValue = try? container.decode(String.self, forKey: "engine_v2")
        self.engine = rawValue.flatMap(NetworkEngineKind.init(rawValue:)) ?? NetworkEngineSettings.defaultSettings.engine
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        
        try container.encode(self.engine.rawValue, forKey: "engine_v2")
    }
}
