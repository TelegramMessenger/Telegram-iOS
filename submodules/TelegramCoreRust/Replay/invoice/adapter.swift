enum Api {
    enum LabeledPrice {
        struct Fields {
            let label: String
            let amount: Int64
        }

        case labeledPrice(Fields)
    }

    enum Invoice {
        struct Fields {
            let flags: Int32
            let currency: String
            let prices: [LabeledPrice]
            let maxTipAmount: Int64?
            let suggestedTipAmounts: [Int64]?
            let termsUrl: String?
            let subscriptionPeriod: Int32?
        }

        case invoice(Fields)
    }
}

func invoiceReplayOptional<Value>(_ value: Value?) -> Any {
    if let value { return value }
    return NSNull()
}

func run(_ x: [String: Any]) -> Any {
    let prices = (x["prices"] as! [[String: String]]).map { fields in
        Api.LabeledPrice.labeledPrice(.init(label: fields["label"]!, amount: Int64(fields["amount"]!)!))
    }
    let invoice = BotPaymentInvoice(apiInvoice: .invoice(.init(
        flags: x["flags"] as! Int32,
        currency: x["currency"] as! String,
        prices: prices,
        maxTipAmount: (x["maxTipAmount"] as? String).map { Int64($0)! },
        suggestedTipAmounts: (x["suggestedTipAmounts"] as? [String]).map { $0.map { Int64($0)! } },
        termsUrl: x["termsUrl"] as? String,
        subscriptionPeriod: x["subscriptionPeriod"] as? Int32
    )))
    let tip = invoice.tip.map { tip in
        ["max": String(tip.max), "suggested": tip.suggested.map { String($0) }] as [String: Any]
    }
    let terms = invoice.termsInfo.map { terms in
        ["termsUrl": terms.termsUrl, "isRecurrent": terms.isRecurrent] as [String: Any]
    }
    return [
        "isTest": invoice.isTest,
        "requestedFields": invoice.requestedFields.rawValue,
        "currency": invoice.currency,
        "prices": invoice.prices.map { ["label": $0.label, "amount": String($0.amount)] },
        "tip": invoiceReplayOptional(tip),
        "termsInfo": invoiceReplayOptional(terms),
        "subscriptionPeriod": invoiceReplayOptional(invoice.subscriptionPeriod)
    ] as [String: Any]
}
