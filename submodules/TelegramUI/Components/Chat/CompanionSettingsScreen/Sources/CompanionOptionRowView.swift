import Foundation
import UIKit
import ChatCompanion

/// A horizontal row of option cards (a thumbnail and a name), one of them selected.
final class CompanionOptionRowView: UIView {
    static let cardSize = CGSize(width: 76.0, height: 92.0)
    private static let spacing: CGFloat = 8.0
    private static let imageQueue = DispatchQueue(label: "org.telegram.companion.thumbnails", qos: .userInitiated)
    private static var imageCache: [String: UIImage] = [:]

    private final class Card: UIControl {
        let imageView = UIImageView()
        let label = UILabel()
        var id = ""

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.layer.cornerRadius = 12.0
            self.layer.borderWidth = 2.0
            self.imageView.contentMode = .scaleAspectFit
            self.imageView.isUserInteractionEnabled = false
            self.label.font = UIFont.systemFont(ofSize: 11.0, weight: .medium)
            self.label.textAlignment = .center
            self.label.isUserInteractionEnabled = false
            self.addSubview(self.imageView)
            self.addSubview(self.label)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            self.imageView.frame = CGRect(x: (self.bounds.width - 64.0) / 2.0, y: 4.0, width: 64.0, height: 64.0)
            self.label.frame = CGRect(x: 2.0, y: 70.0, width: self.bounds.width - 4.0, height: 16.0)
        }
    }

    private let scrollView = UIScrollView()
    private var cards: [Card] = []
    var selected: ((String) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.scrollView.showsHorizontalScrollIndicator = false
        self.scrollView.alwaysBounceHorizontal = true
        self.scrollView.clipsToBounds = false
        self.addSubview(self.scrollView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(options: [CompanionLookCatalog.Option], selectedId: String, textColor: UIColor, cardColor: UIColor, accentColor: UIColor, width: CGFloat, sideInset: CGFloat) {
        if self.cards.map(\.id) != options.map(\.id) {
            self.cards.forEach { $0.removeFromSuperview() }
            self.cards = options.map { option in
                let card = Card()
                card.id = option.id
                card.label.text = option.name
                card.addTarget(self, action: #selector(self.cardTapped(_:)), for: .touchUpInside)
                self.scrollView.addSubview(card)
                CompanionOptionRowView.loadImage(option.thumbnailPath) { [weak card] image in
                    card?.imageView.image = image
                }
                return card
            }
            self.scrollView.contentOffset = .zero
        }
        for (index, card) in self.cards.enumerated() {
            card.frame = CGRect(origin: CGPoint(x: sideInset + CGFloat(index) * (CompanionOptionRowView.cardSize.width + CompanionOptionRowView.spacing), y: 0.0), size: CompanionOptionRowView.cardSize)
            card.backgroundColor = cardColor
            card.label.textColor = textColor
            card.layer.borderColor = (card.id == selectedId ? accentColor : UIColor.clear).cgColor
            card.isSelected = card.id == selectedId
        }
        self.scrollView.frame = CGRect(x: 0.0, y: 0.0, width: width, height: CompanionOptionRowView.cardSize.height)
        let contentWidth = sideInset * 2.0 + CGFloat(self.cards.count) * CompanionOptionRowView.cardSize.width + CGFloat(max(0, self.cards.count - 1)) * CompanionOptionRowView.spacing
        self.scrollView.contentSize = CGSize(width: contentWidth, height: CompanionOptionRowView.cardSize.height)
    }

    @objc private func cardTapped(_ card: Card) {
        self.selected?(card.id)
    }

    /// Thumbnails decode off the main thread, once.
    private static func loadImage(_ path: String, completion: @escaping (UIImage?) -> Void) {
        if let image = CompanionOptionRowView.imageCache[path] {
            completion(image)
            return
        }
        CompanionOptionRowView.imageQueue.async {
            let image = UIImage(contentsOfFile: path).flatMap { $0.preparingForDisplay() ?? $0 }
            DispatchQueue.main.async {
                if let image {
                    CompanionOptionRowView.imageCache[path] = image
                }
                completion(image)
            }
        }
    }
}
