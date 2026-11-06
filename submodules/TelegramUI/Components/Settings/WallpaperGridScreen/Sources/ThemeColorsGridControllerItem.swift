import Foundation
import UIKit
import Display
import TelegramCore
import SwiftSignalKit
import AsyncDisplayKit
import AccountContext
import GridMessageSelectionNode
import SettingsThemeWallpaperNode

final class ThemeColorsGridControllerItem: GridItem {
    let context: AccountContext
    let wallpaper: TelegramWallpaper
    let selected: Bool
    let interaction: ThemeColorsGridControllerInteraction
    /// VoiceOver name of the tile ("Color 3").
    let accessibilityLabel: String
    
    let section: GridSection? = nil
    
    init(context: AccountContext, wallpaper: TelegramWallpaper, selected: Bool, interaction: ThemeColorsGridControllerInteraction, accessibilityLabel: String) {
        self.context = context
        self.wallpaper = wallpaper
        self.selected = selected
        self.interaction = interaction
        self.accessibilityLabel = accessibilityLabel
    }
    
    func node(layout: GridNodeLayout, synchronousLoad: Bool) -> GridItemNode {
        let node = ThemeColorsGridControllerItemNode()
        node.setup(context: self.context, wallpaper: self.wallpaper, selected: self.selected, interaction: self.interaction, accessibilityLabel: self.accessibilityLabel)
        return node
    }
    
    func update(node: GridItemNode) {
        guard let node = node as? ThemeColorsGridControllerItemNode else {
            assertionFailure()
            return
        }
        node.setup(context: self.context, wallpaper: self.wallpaper, selected: self.selected, interaction: self.interaction, accessibilityLabel: self.accessibilityLabel)
    }
}

final class ThemeColorsGridControllerItemNode: GridItemNode {
    private let wallpaperNode: SettingsThemeWallpaperNode
    private var selectionNode: GridMessageSelectionNode?
    
    private var currentState: (AccountContext, TelegramWallpaper, Bool)?
    private var interaction: ThemeColorsGridControllerInteraction?
    
    override init() {
        self.wallpaperNode = SettingsThemeWallpaperNode(displayLoading: false)
        super.init()
        
        self.clipsToBounds = true

        self.addSubnode(self.wallpaperNode)
        
        // VoiceOver: the tile is one button (its wallpaper node's own button is then not a separate, unnamed element).
        self.isAccessibilityElement = true
        self.accessibilityTraits = .button
    }
    
    override func didLoad() {
        super.didLoad()
        
        self.view.layer.cornerRadius = 16.0

        self.view.isExclusiveTouch = true
        self.view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:))))
    }
    
    func setup(context: AccountContext, wallpaper: TelegramWallpaper, selected: Bool, interaction: ThemeColorsGridControllerInteraction, accessibilityLabel: String) {
        self.interaction = interaction
        
        self.accessibilityLabel = accessibilityLabel
        self.accessibilityTraits = selected ? [.button, .selected] : .button
        
        if self.currentState == nil || self.currentState!.0 !== context || wallpaper != self.currentState!.1 || selected != self.currentState!.2 {
            self.currentState = (context, wallpaper, selected)
            self.setNeedsLayout()
        }
    }
    
    @objc func tapGesture(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state {
            if let (_, wallpaper, _) = self.currentState {
                self.interaction?.openWallpaper(wallpaper)
            }
        }
    }
    
    override func accessibilityActivate() -> Bool {
        guard let (_, wallpaper, _) = self.currentState, let interaction = self.interaction else {
            return false
        }
        interaction.openWallpaper(wallpaper)
        return true
    }
    
    override func layout() {
        super.layout()
        
        let bounds = self.bounds
        if let (context, wallpaper, selected) = self.currentState {
            self.wallpaperNode.setWallpaper(context: context, wallpaper: wallpaper, selected: selected, size: bounds.size)
            self.selectionNode?.frame = CGRect(origin: CGPoint(), size: bounds.size)
        }
    }
}
