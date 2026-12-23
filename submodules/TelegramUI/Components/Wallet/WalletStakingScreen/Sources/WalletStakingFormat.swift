import Foundation
import UIKit
import AppBundle
import Display
import TelegramPresentationData
import TelegramStringFormatting

/// The yield as it is shown: 0.042 is "4.2%", at most two decimals.
public func walletStakingPercentText(apr: Double, dateTimeFormat: PresentationDateTimeFormat) -> String {
    let value = apr.isFinite ? max(0.0, apr * 100.0) : 0.0
    var text = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
    while text.hasSuffix("0") {
        text.removeLast()
    }
    if text.hasSuffix(".") {
        text.removeLast()
    }
    return text.replacingOccurrences(of: ".", with: dateTimeFormat.decimalSeparator) + "%"
}

public func walletStakingGramsText(_ amount: Int64, strings: PresentationStrings, dateTimeFormat: PresentationDateTimeFormat) -> String {
    return formatTonAmountText(amount, dateTimeFormat: dateTimeFormat, maxDecimalPositions: 2, formatString: strings.Currency_Grams)
}

/// The time left until `timestamp` as a clock ("44:24").
public func walletStakingCountdownText(until timestamp: Int32, now: Int32) -> String {
    return stringForDuration(max(0, timestamp - now))
}

public func walletStakingCurrentTimestamp() -> Int32 {
    return Int32(Date().timeIntervalSince1970)
}

public enum WalletStakingIcon {
    case earnings
    case clock
}

/// A white glyph on the green circle the staking rows lead with.
public func generateWalletStakingIcon(_ icon: WalletStakingIcon, size: CGSize) -> UIImage? {
    return generateImage(size, rotatedContext: { size, context in
        let bounds = CGRect(origin: .zero, size: size)
        context.clear(bounds)
        context.addEllipse(in: bounds)
        context.clip()
        var locations: [CGFloat] = [0.0, 1.0]
        let colors = [UIColor(rgb: 0x72d98b).cgColor, UIColor(rgb: 0x53b86d).cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: &locations) {
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0.0, y: size.height), options: [])
        }
        switch icon {
        case .earnings:
            if let image = generateTintedImage(image: UIImage(bundleImageName: "Item List/Icons/Earnings"), color: .white), let cgImage = image.cgImage {
                let side = floor(size.width * 0.75)
                let imageSize = image.size.aspectFitted(CGSize(width: side, height: side))
                let imageFrame = CGRect(origin: CGPoint(x: (size.width - imageSize.width) * 0.5, y: (size.height - imageSize.height) * 0.5), size: imageSize)
                context.saveGState()
                context.translateBy(x: imageFrame.midX, y: imageFrame.midY)
                context.scaleBy(x: 1.0, y: -1.0)
                context.translateBy(x: -imageFrame.midX, y: -imageFrame.midY)
                context.draw(cgImage, in: imageFrame)
                context.restoreGState()
            }
        case .clock:
            let faceSide = size.width * 0.51
            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            context.setFillColor(UIColor.white.cgColor)
            context.fillEllipse(in: CGRect(x: center.x - faceSide * 0.5, y: center.y - faceSide * 0.5, width: faceSide, height: faceSide))
            context.setStrokeColor(UIColor(rgb: 0x62c87c).cgColor)
            context.setLineWidth(size.width * 0.05)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.move(to: CGPoint(x: center.x, y: center.y - faceSide * 0.33))
            context.addLine(to: center)
            context.addLine(to: CGPoint(x: center.x + faceSide * 0.21, y: center.y + faceSide * 0.2))
            context.strokePath()
        }
    })
}

/// A number in a circle, for the parts of a withdrawal.
public func generateWalletStakingPartIcon(_ index: Int, color: UIColor) -> UIImage? {
    return generateImage(CGSize(width: 15.0, height: 15.0), rotatedContext: { size, context in
        let bounds = CGRect(origin: .zero, size: size)
        context.clear(bounds)
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(1.0)
        context.strokeEllipse(in: bounds.insetBy(dx: 0.5, dy: 0.5))
        let text = NSAttributedString(string: "\(index)", font: Font.medium(9.0), textColor: color)
        let textSize = text.size()
        UIGraphicsPushContext(context)
        text.draw(at: CGPoint(x: (size.width - textSize.width) * 0.5, y: (size.height - textSize.height) * 0.5))
        UIGraphicsPopContext()
    })
}

enum WalletStakingButtonIcon {
    case plus
    case minus
}

/// A filled circle with the sign cut out of it.
func generateWalletStakingButtonIcon(_ icon: WalletStakingButtonIcon, color: UIColor) -> UIImage? {
    return generateImage(CGSize(width: 16.0, height: 16.0), rotatedContext: { size, context in
        let bounds = CGRect(origin: .zero, size: size)
        context.clear(bounds)
        context.setFillColor(color.cgColor)
        context.fillEllipse(in: bounds)
        context.setBlendMode(.clear)
        context.setLineWidth(1.66)
        context.setLineCap(.round)
        context.setStrokeColor(UIColor.clear.cgColor)
        context.move(to: CGPoint(x: 4.5, y: size.height * 0.5))
        context.addLine(to: CGPoint(x: size.width - 4.5, y: size.height * 0.5))
        if case .plus = icon {
            context.move(to: CGPoint(x: size.width * 0.5, y: 4.5))
            context.addLine(to: CGPoint(x: size.width * 0.5, y: size.height - 4.5))
        }
        context.strokePath()
    })
}
