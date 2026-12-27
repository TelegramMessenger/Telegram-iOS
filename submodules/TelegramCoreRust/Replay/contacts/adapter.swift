private func fixtureContact(_ input: [String: Any]) -> DeviceContact {
    let numbers = (input["numbers"] as! [[String: String]]).map { fields in
        let normalized = DeviceContactNormalizedPhoneNumber(rawValue: fields["normalized"]!)
        let number = DeviceContactPhoneNumberValue(plain: fields["plain"]!, normalized: normalized)
        return DeviceContactPhoneNumber(label: fields["label"]!, number: number)
    }
    return DeviceContact(id: input["id"] as! String, firstName: input["firstName"] as! String, lastName: input["lastName"] as! String, phoneNumbers: numbers)
}

func run(_ input: [String: Any]) -> Any {
    if let strings = input["rawNumbers"] as? [String] {
        let numbers = strings.map(DeviceContactNormalizedPhoneNumber.init(rawValue:))
        return ["rawValues": numbers.map(\.rawValue), "distinct": Set(numbers).count] as [String: Any]
    }
    if let pairs = input["labeledPairs"] as? [[[String: String]]] {
        return pairs.map { pair in
            let first = PhoneNumberWithLabel(label: pair[0]["label"]!, number: pair[0]["number"]!)
            let second = PhoneNumberWithLabel(label: pair[1]["label"]!, number: pair[1]["number"]!)
            return first == second
        }
    }
    let fields = input["contact"] as! [String: Any]
    let original = fixtureContact(fields)
    return (input["changes"] as! [[String: Any]]).map { changes in
        let changed = fixtureContact(fields.merging(changes, uniquingKeysWith: { _, new in new }))
        return original == changed
    }
}
