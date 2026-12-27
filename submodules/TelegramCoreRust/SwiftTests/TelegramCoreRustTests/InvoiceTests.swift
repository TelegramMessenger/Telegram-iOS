import XCTest
@testable import TelegramCore

final class InvoiceTests: XCTestCase {
    func testInvoiceMapping() throws {
        try replay("invoice") { input in
            func nullable<Value>(_ value: Value?) -> Any {
                if let value { return value }
                return NSNull()
            }

            let flags = try XCTUnwrap(input["flags"] as? Int32)
            let currency = try XCTUnwrap(input["currency"] as? String)
            let prices = try XCTUnwrap(input["prices"] as? [[String: String]]).map { price in
                let label = try XCTUnwrap(price["label"])
                let amount = try XCTUnwrap(price["amount"].flatMap { Int64($0) })
                return (label: label, amount: amount)
            }
            let maximum = try (input["maxTipAmount"] as? String).map { try XCTUnwrap(Int64($0)) }
            let suggestions = try (input["suggestedTipAmounts"] as? [String]).map { amounts in
                try amounts.map { try XCTUnwrap(Int64($0)) }
            }
            let invoice = BotPaymentInvoice(apiInvoice: .invoice(.init(
                flags: flags,
                currency: currency,
                prices: prices.map { .labeledPrice(.init(label: $0.label, amount: $0.amount)) },
                maxTipAmount: maximum,
                suggestedTipAmounts: suggestions,
                termsUrl: input["termsUrl"] as? String,
                subscriptionPeriod: input["subscriptionPeriod"] as? Int32
            )))
            return [
                "isTest": invoice.isTest,
                "requestedFields": invoice.requestedFields.rawValue,
                "currency": invoice.currency,
                "prices": invoice.prices.map { ["label": $0.label, "amount": String($0.amount)] },
                "tip": nullable(invoice.tip.map { ["max": String($0.max), "suggested": $0.suggested.map { String($0) }] as [String: Any] }),
                "termsInfo": nullable(invoice.termsInfo.map { ["termsUrl": $0.termsUrl, "isRecurrent": $0.isRecurrent] as [String: Any] }),
                "subscriptionPeriod": nullable(invoice.subscriptionPeriod)
            ] as [String: Any]
        }
    }
}
