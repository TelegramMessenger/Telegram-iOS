func run(_ input: [String: Any]) -> Any {
    let name = input["name"] as! String
    let result: AddressNameFormatError?
    if let canEmpty = input["canEmpty"] as? Bool {
        result = _internal_checkAddressNameFormat(name, canEmpty: canEmpty)
    } else {
        result = _internal_checkAddressNameFormat(name)
    }
    if let result {
        return String(describing: result)
    }
    return NSNull()
}
