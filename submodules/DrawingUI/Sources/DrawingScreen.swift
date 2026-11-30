import Foundation
import UIKit
import CoreServices
import AsyncDisplayKit
import Display
import ComponentFlow
import LegacyComponents
import TelegramCore
import SwiftSignalKit
import TelegramPresentationData
import AccountContext
import AppBundle
import PresentationDataUtils
import LegacyComponents
import ComponentDisplayAdapters
import LottieAnimationComponent
import ViewControllerComponent
import BlurredBackgroundComponent
import MultilineTextComponent
import ContextUI
import ChatEntityKeyboardInputNode
import EntityKeyboard
import TelegramUIPreferences
import FastBlur
import MediaEditor
import StoryCaptionsModel
import MediaEditorBottomControls
import StickerPickerScreen
import ImageObjectSeparation
import ImageInpainting
import SaveProgressScreen
import GlassBarButtonComponent
import GlassControls
import BundleIconComponent
import UniformTypeIdentifiers

public struct DrawingResultData {
    public let data: Data?
    public let drawingImage: UIImage?
    public let entities: [CodableDrawingEntity]
}

public enum DrawingToolState: Equatable, Codable {
    private enum CodingKeys: String, CodingKey {
        case type
        case brushState
        case eraserState
    }
    
    enum Key: Int32, RawRepresentable, CaseIterable, Codable {
        case pen = 0
        case arrow = 1
        case marker = 2
        case neon = 3
        case blur = 4
        case eraser = 5
    }
    
    public struct BrushState: Equatable, Codable {
        private enum CodingKeys: String, CodingKey {
            case color
            case size
        }
        
        public let color: DrawingColor
        public let size: CGFloat
        
        public init(color: DrawingColor, size: CGFloat) {
            self.color = color
            self.size = size
        }
        
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.color = try container.decode(DrawingColor.self, forKey: .color)
            self.size = try container.decode(CGFloat.self, forKey: .size)
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(self.color, forKey: .color)
            try container.encode(self.size, forKey: .size)
        }
        
        func withUpdatedColor(_ color: DrawingColor) -> BrushState {
            return BrushState(color: color, size: self.size)
        }
        
        func withUpdatedSize(_ size: CGFloat) -> BrushState {
            return BrushState(color: self.color, size: size)
        }
    }
    
    public struct EraserState: Equatable, Codable {
        private enum CodingKeys: String, CodingKey {
            case size
        }
        
        public let size: CGFloat
        
        public init(size: CGFloat) {
            self.size = size
        }
        
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.size = try container.decode(CGFloat.self, forKey: .size)
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(self.size, forKey: .size)
        }
        
        func withUpdatedSize(_ size: CGFloat) -> EraserState {
            return EraserState(size: size)
        }
    }
    
    case pen(BrushState)
    case arrow(BrushState)
    case marker(BrushState)
    case neon(BrushState)
    case blur(EraserState)
    case eraser(EraserState)
    
    public func withUpdatedColor(_ color: DrawingColor) -> DrawingToolState {
        switch self {
        case let .pen(state):
            return .pen(state.withUpdatedColor(color))
        case let .arrow(state):
            return .arrow(state.withUpdatedColor(color))
        case let .marker(state):
            return .marker(state.withUpdatedColor(color))
        case let .neon(state):
            return .neon(state.withUpdatedColor(color))
        case .blur, .eraser:
            return self
        }
    }
    
    public func withUpdatedSize(_ size: CGFloat) -> DrawingToolState {
        switch self {
        case let .pen(state):
            return .pen(state.withUpdatedSize(size))
        case let .arrow(state):
            return .arrow(state.withUpdatedSize(size))
        case let .marker(state):
            return .marker(state.withUpdatedSize(size))
        case let .neon(state):
            return .neon(state.withUpdatedSize(size))
        case let .blur(state):
            return .blur(state.withUpdatedSize(size))
        case let .eraser(state):
            return .eraser(state.withUpdatedSize(size))
        }
    }
    
    public var color: DrawingColor? {
        switch self {
        case let .pen(state), let .arrow(state), let .marker(state), let .neon(state):
            return state.color
        default:
            return nil
        }
    }
    
    public var size: CGFloat? {
        switch self {
        case let .pen(state), let .arrow(state), let .marker(state), let .neon(state):
            return state.size
        case let .blur(state), let .eraser(state):
            return state.size
        }
    }
    
    var key: DrawingToolState.Key {
        switch self {
        case .pen:
            return .pen
        case .arrow:
            return .arrow
        case .marker:
            return .marker
        case .neon:
            return .neon
        case .blur:
            return .blur
        case .eraser:
            return .eraser
        }
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let typeValue = try container.decode(Int32.self, forKey: .type)
        if let type = DrawingToolState.Key(rawValue: typeValue) {
            switch type {
            case .pen:
                self = .pen(try container.decode(BrushState.self, forKey: .brushState))
            case .arrow:
                self = .arrow(try container.decode(BrushState.self, forKey: .brushState))
            case .marker:
                self = .marker(try container.decode(BrushState.self, forKey: .brushState))
            case .neon:
                self = .neon(try container.decode(BrushState.self, forKey: .brushState))
            case .blur:
                self = .blur(try container.decode(EraserState.self, forKey: .eraserState))
            case .eraser:
                self = .eraser(try container.decode(EraserState.self, forKey: .eraserState))
            }
        } else {
            self = .pen(BrushState(color: DrawingColor(rgb: 0x000000), size: 0.5))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .pen(state):
            try container.encode(DrawingToolState.Key.pen.rawValue, forKey: .type)
            try container.encode(state, forKey: .brushState)
        case let .arrow(state):
            try container.encode(DrawingToolState.Key.arrow.rawValue, forKey: .type)
            try container.encode(state, forKey: .brushState)
        case let .marker(state):
            try container.encode(DrawingToolState.Key.marker.rawValue, forKey: .type)
            try container.encode(state, forKey: .brushState)
        case let .neon(state):
            try container.encode(DrawingToolState.Key.neon.rawValue, forKey: .type)
            try container.encode(state, forKey: .brushState)
        case let .blur(state):
            try container.encode(DrawingToolState.Key.blur.rawValue, forKey: .type)
            try container.encode(state, forKey: .eraserState)
        case let .eraser(state):
            try container.encode(DrawingToolState.Key.eraser.rawValue, forKey: .type)
            try container.encode(state, forKey: .eraserState)
        }
    }
}

struct DrawingState: Equatable {
    let selectedTool: DrawingToolState.Key
    let tools: [DrawingToolState]
    
    var currentToolState: DrawingToolState {
        return self.toolState(for: self.selectedTool)
    }
    
    func toolState(for key: DrawingToolState.Key) -> DrawingToolState {
        for tool in self.tools {
            if tool.key == key {
                return tool
            }
        }
        return .eraser(DrawingToolState.EraserState(size: 0.5))
    }
    
    func withUpdatedSelectedTool(_ selectedTool: DrawingToolState.Key) -> DrawingState {
        return DrawingState(
            selectedTool: selectedTool,
            tools: self.tools
        )
    }
    
    func withUpdatedTools(_ tools: [DrawingToolState]) -> DrawingState {
        return DrawingState(
            selectedTool: self.selectedTool,
            tools: tools
        )
    }
    
    func withUpdatedColor(_ color: DrawingColor) -> DrawingState {
        var tools = self.tools
        if let index = tools.firstIndex(where: { $0.key == self.selectedTool }) {
            let updated = tools[index].withUpdatedColor(color)
            tools.remove(at: index)
            tools.insert(updated, at: index)
        }
        
        return DrawingState(
            selectedTool: self.selectedTool,
            tools: tools
        )
    }
    
    func withUpdatedSize(_ size: CGFloat) -> DrawingState {
        var tools = self.tools
        if let index = tools.firstIndex(where: { $0.key == self.selectedTool }) {
            let updated = tools[index].withUpdatedSize(size)
            tools.remove(at: index)
            tools.insert(updated, at: index)
        }
        
        return DrawingState(
            selectedTool: self.selectedTool,
            tools: tools
        )
    }
            
    static var initial: DrawingState {
        return DrawingState(
            selectedTool: .pen,
            tools: [
                .pen(DrawingToolState.BrushState(color: DrawingColor(rgb: 0xff453a), size: 0.23)),
                .arrow(DrawingToolState.BrushState(color: DrawingColor(rgb: 0xff8a00), size: 0.23)),
                .marker(DrawingToolState.BrushState(color: DrawingColor(rgb: 0xffd60a), size: 0.75)),
                .neon(DrawingToolState.BrushState(color: DrawingColor(rgb: 0x34c759), size: 0.4)),
                .blur(DrawingToolState.EraserState(size: 0.5)),
                .eraser(DrawingToolState.EraserState(size: 0.5))
            ]
        )
    }
    
    func forVideo() -> DrawingState {
        return DrawingState(
            selectedTool: self.selectedTool,
            tools: self.tools.filter { tool in
                if case .blur = tool {
                    return false
                } else {
                    return true
                }
            }
        )
    }
}

final class DrawingSettings: Codable, Equatable {
    let tools: [DrawingToolState]
    let colors: [DrawingColor]
    
    init(tools: [DrawingToolState], colors: [DrawingColor]) {
        self.tools = tools
        self.colors = colors
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        if let data = try container.decodeIfPresent(Data.self, forKey: "tools"), let tools = try? JSONDecoder().decode([DrawingToolState].self, from: data) {
            self.tools = tools
        } else {
            self.tools = DrawingState.initial.tools
        }
        
        if let data = try container.decodeIfPresent(Data.self, forKey: "colors"), let colors = try? JSONDecoder().decode([DrawingColor].self, from: data) {
            self.colors = colors
        } else {
            self.colors = []
        }
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        
        if let data = try? JSONEncoder().encode(self.tools) {
            try container.encode(data, forKey: "tools")
        }
        if let data = try? JSONEncoder().encode(self.colors) {
            try container.encode(data, forKey: "colors")
        }
    }
    
    static func ==(lhs: DrawingSettings, rhs: DrawingSettings) -> Bool {
        return lhs.tools == rhs.tools && lhs.colors == rhs.colors
    }
}

private final class ReferenceContentSource: ContextReferenceContentSource {
    private let sourceView: UIView
    private let contentArea: CGRect
    private let customPosition: CGPoint
    private let actionsPosition: ContextControllerReferenceViewInfo.ActionsPosition
    
    init(sourceView: UIView, contentArea: CGRect, customPosition: CGPoint, actionsPosition: ContextControllerReferenceViewInfo.ActionsPosition = .top) {
        self.sourceView = sourceView
        self.contentArea = contentArea
        self.customPosition = customPosition
        self.actionsPosition = actionsPosition
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: self.contentArea, customPosition: self.customPosition, actionsPosition: self.actionsPosition)
    }
}

private final class BlurredGradientComponent: Component {
    enum Position {
        case top
        case bottom
    }
    
    let position: Position
    let tag: AnyObject?

    public init(
        position: Position,
        tag: AnyObject?
    ) {
        self.position = position
        self.tag = tag
    }
    
    public static func ==(lhs: BlurredGradientComponent, rhs: BlurredGradientComponent) -> Bool {
        if lhs.position != rhs.position {
            return false
        }
        return true
    }
    
    public final class View: BlurredBackgroundView, ComponentTaggedView {
        private var component: BlurredGradientComponent?
        
        public func matches(tag: Any) -> Bool {
            if let component = self.component, let componentTag = component.tag {
                let tag = tag as AnyObject
                if componentTag === tag {
                    return true
                }
            }
            return false
        }
        
        private var gradientMask = UIImageView()
        private var gradientForeground = SimpleGradientLayer()
        
        public func update(component: BlurredGradientComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            self.component = component
            
            self.isUserInteractionEnabled = false
            
            self.updateColor(color: UIColor(rgb: 0x000000, alpha: component.position == .top ? 0.15 : 0.25), transition: transition.containedViewLayoutTransition)
           
            if self.mask == nil {
                self.mask = self.gradientMask
                self.gradientMask.image = generateGradientImage(
                    size: CGSize(width: 1.0, height: availableSize.height),
                    colors: [UIColor(rgb: 0xffffff, alpha: 1.0), UIColor(rgb: 0xffffff, alpha: 1.0), UIColor(rgb: 0xffffff, alpha: 0.0)],
                    locations: component.position == .top ? [0.0, 0.8, 1.0] : [1.0, 0.5, 0.0],
                    direction: .vertical
                )
                
                self.gradientForeground.colors = [UIColor(rgb: 0x000000, alpha: 0.35).cgColor, UIColor(rgb: 0x000000, alpha: 0.0).cgColor]
                self.gradientForeground.startPoint = CGPoint(x: 0.5, y: component.position == .top ? 0.0 : 1.0)
                self.gradientForeground.endPoint = CGPoint(x: 0.5, y: component.position == .top ? 1.0 : 0.0)
                
                self.layer.addSublayer(self.gradientForeground)
            }
            
            transition.setFrame(view: self.gradientMask, frame: CGRect(origin: .zero, size: availableSize))
            transition.setFrame(layer: self.gradientForeground, frame: CGRect(origin: .zero, size: availableSize))
            
            self.update(size: availableSize, transition: transition.containedViewLayoutTransition)
            
            return availableSize
        }
    }
    
    public func makeView() -> View {
        return View(color: nil, enableBlur: true)
    }
    
    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}


enum DrawingScreenTransition {
    case animateIn
    case animateOut
}

private let topGradientTag = GenericComponentViewTag()
private let bottomGradientTag = GenericComponentViewTag()
private let undoButtonTag = GenericComponentViewTag()
private let redoButtonTag = GenericComponentViewTag()
private let clearAllButtonTag = GenericComponentViewTag()
private let topButtonsTag = GenericComponentViewTag()
private let colorButtonTag = GenericComponentViewTag()
private let addButtonTag = GenericComponentViewTag()
private let toolsTag = GenericComponentViewTag()
private let modeTag = GenericComponentViewTag()
private let textSettingsTag = GenericComponentViewTag()
private let sizeSliderTag = GenericComponentViewTag()
private let fontTag = GenericComponentViewTag()
private let color1Tag = GenericComponentViewTag()
private let color2Tag = GenericComponentViewTag()
private let color3Tag = GenericComponentViewTag()
private let color4Tag = GenericComponentViewTag()
private let color5Tag = GenericComponentViewTag()
private let color6Tag = GenericComponentViewTag()
private let color7Tag = GenericComponentViewTag()
private let color8Tag = GenericComponentViewTag()
private let colorTags = [color1Tag, color2Tag, color3Tag, color4Tag, color5Tag, color6Tag, color7Tag, color8Tag]
private let cancelButtonTag = GenericComponentViewTag()
private let doneButtonTag = GenericComponentViewTag()

enum DrawingMode: Int {
    case drawing
    case sticker
    case text
}

public func drawingScreenUsesIconTextEditingButtons(sourceHint: DrawingScreen.SourceHint?) -> Bool {
    switch sourceHint {
    case .chatMediaEditor, .storyEditor:
        return true
    case .none:
        return false
    }
}

public func drawingScreenSkipsBottomControls(sourceHint: DrawingScreen.SourceHint?, externalControls: Bool) -> Bool {
    return externalControls
}

public func drawingScreenExternalControlsAreVisible(isDrawing: Bool, isInteractingWithEntities: Bool, isEditingText: Bool) -> Bool {
    return !isDrawing && !isInteractingWithEntities && !isEditingText
}

private let drawingScreenTopButtonsBlurRadius: CGFloat = 8.0

enum DrawingScreenExternalAction {
    case apply
    case dismiss
    case mode(DrawingMode)
}

private final class DrawingScreenComponent: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment
    
    let context: AccountContext
    let sourceHint: DrawingScreen.SourceHint?
    let externalControls: Bool
    let existingStickerPickerInputData: Promise<StickerPickerInput>?
    let isVideo: Bool
    let isAvatar: Bool
    let isInteractingWithEntities: Bool
    let present: (ViewController) -> Void
    let updateState: ActionSlot<DrawingView.NavigationState>
    let updateColor: ActionSlot<DrawingColor>
    let performAction: ActionSlot<DrawingView.Action>
    let updateToolState: ActionSlot<DrawingToolState>
    let updateSelectedEntity: ActionSlot<DrawingEntity?>
    let insertEntity: ActionSlot<DrawingEntity>
    let deselectEntity: ActionSlot<Void>
    let updateEntitiesPlayback: ActionSlot<Bool>
    let previewBrushSize: ActionSlot<CGFloat?>
    let dismissEyedropper: ActionSlot<Void>
    let requestPresentColorPicker: ActionSlot<Void>
    let toggleWithEraser: ActionSlot<Void>
    let toggleWithPreviousTool: ActionSlot<Void>
    let insertSticker: ActionSlot<Void>
    let insertText: ActionSlot<Void>
    let updateEntityView: ActionSlot<(UUID, Bool)>
    let endEditingTextEntityView: ActionSlot<(UUID, Bool)>
    let entityViewForEntity: (DrawingEntity) -> DrawingEntityView?
    let presentGallery: (() -> Void)?
    let captionsActions: (canAdd: () -> Bool, add: () -> Void)?
    let apply: ActionSlot<Void>
    let dismiss: ActionSlot<Void>
    let externalAction: ActionSlot<DrawingScreenExternalAction>
    let externalStateUpdated: (DrawingMode, Bool) -> Void
    
    let presentColorPicker: (DrawingColor) -> Void
    let presentFastColorPicker: (UIView) -> Void
    let updateFastColorPickerPan: (CGPoint) -> Void
    let dismissFastColorPicker: () -> Void
    let presentFontPicker: (UIView) -> Void
    
    init(
        context: AccountContext,
        sourceHint: DrawingScreen.SourceHint?,
        externalControls: Bool,
        existingStickerPickerInputData: Promise<StickerPickerInput>?,
        isVideo: Bool,
        isAvatar: Bool,
        isInteractingWithEntities: Bool,
        present: @escaping (ViewController) -> Void,
        updateState: ActionSlot<DrawingView.NavigationState>,
        updateColor: ActionSlot<DrawingColor>,
        performAction: ActionSlot<DrawingView.Action>,
        updateToolState: ActionSlot<DrawingToolState>,
        updateSelectedEntity: ActionSlot<DrawingEntity?>,
        insertEntity: ActionSlot<DrawingEntity>,
        deselectEntity: ActionSlot<Void>,
        updateEntitiesPlayback: ActionSlot<Bool>,
        previewBrushSize: ActionSlot<CGFloat?>,
        dismissEyedropper: ActionSlot<Void>,
        requestPresentColorPicker: ActionSlot<Void>,
        toggleWithEraser: ActionSlot<Void>,
        toggleWithPreviousTool: ActionSlot<Void>,
        insertSticker: ActionSlot<Void>,
        insertText: ActionSlot<Void>,
        updateEntityView: ActionSlot<(UUID, Bool)>,
        endEditingTextEntityView: ActionSlot<(UUID, Bool)>,
        entityViewForEntity: @escaping (DrawingEntity) -> DrawingEntityView?,
        presentGallery: (() -> Void)?,
        captionsActions: (canAdd: () -> Bool, add: () -> Void)?,
        apply: ActionSlot<Void>,
        dismiss: ActionSlot<Void>,
        externalAction: ActionSlot<DrawingScreenExternalAction>,
        externalStateUpdated: @escaping (DrawingMode, Bool) -> Void,
        presentColorPicker: @escaping (DrawingColor) -> Void,
        presentFastColorPicker: @escaping (UIView) -> Void,
        updateFastColorPickerPan: @escaping (CGPoint) -> Void,
        dismissFastColorPicker: @escaping () -> Void,
        presentFontPicker: @escaping (UIView) -> Void
    ) {
        self.context = context
        self.sourceHint = sourceHint
        self.externalControls = externalControls
        self.existingStickerPickerInputData = existingStickerPickerInputData
        self.isVideo = isVideo
        self.isAvatar = isAvatar
        self.isInteractingWithEntities = isInteractingWithEntities
        self.present = present
        self.updateState = updateState
        self.updateColor = updateColor
        self.performAction = performAction
        self.updateToolState = updateToolState
        self.updateSelectedEntity = updateSelectedEntity
        self.insertEntity = insertEntity
        self.deselectEntity = deselectEntity
        self.updateEntitiesPlayback = updateEntitiesPlayback
        self.previewBrushSize = previewBrushSize
        self.dismissEyedropper = dismissEyedropper
        self.requestPresentColorPicker = requestPresentColorPicker
        self.toggleWithEraser = toggleWithEraser
        self.toggleWithPreviousTool = toggleWithPreviousTool
        self.insertSticker = insertSticker
        self.insertText = insertText
        self.updateEntityView = updateEntityView
        self.endEditingTextEntityView = endEditingTextEntityView
        self.entityViewForEntity = entityViewForEntity
        self.presentGallery = presentGallery
        self.captionsActions = captionsActions
        self.apply = apply
        self.dismiss = dismiss
        self.externalAction = externalAction
        self.externalStateUpdated = externalStateUpdated
        self.presentColorPicker = presentColorPicker
        self.presentFastColorPicker = presentFastColorPicker
        self.updateFastColorPickerPan = updateFastColorPickerPan
        self.dismissFastColorPicker = dismissFastColorPicker
        self.presentFontPicker = presentFontPicker
    }
    
    static func ==(lhs: DrawingScreenComponent, rhs: DrawingScreenComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.isVideo != rhs.isVideo {
            return false
        }
        if lhs.isAvatar != rhs.isAvatar {
            return false
        }
        if lhs.isInteractingWithEntities != rhs.isInteractingWithEntities {
            return false
        }
        return true
    }
    
    final class State: ComponentState {
        enum ImageKey: Hashable {
            case undo
            case done
            case add
            case fill
            case stroke
            case flip
            case zoomOut
        }
        private var cachedImages: [ImageKey: UIImage] = [:]
        func image(_ key: ImageKey) -> UIImage {
            if let image = self.cachedImages[key] {
                return image
            } else {
                var image: UIImage
                switch key {
                case .undo:
                    image = generateTintedImage(image: UIImage(bundleImageName: "Media Editor/Undo"), color: .white)!
                case .done:
                    image = generateTintedImage(image: UIImage(bundleImageName: "Media Editor/Done"), color: .white)!
                case .add:
                    image = generateTintedImage(image: UIImage(bundleImageName: "Media Editor/Add"), color: .white)!
                case .fill:
                    image = UIImage(bundleImageName: "Media Editor/Fill")!
                case .stroke:
                    image = UIImage(bundleImageName: "Media Editor/Stroke")!
                case .flip:
                    image = UIImage(bundleImageName: "Media Editor/Flip")!
                case .zoomOut:
                    image = generateTintedImage(image: UIImage(bundleImageName: "Media Editor/ZoomOut"), color: .white)!
                }
                cachedImages[key] = image
                return image
            }
        }

        private let context: AccountContext
        private let updateToolState: ActionSlot<DrawingToolState>
        private let insertEntity: ActionSlot<DrawingEntity>
        private let deselectEntity: ActionSlot<Void>
        private let updateEntitiesPlayback: ActionSlot<Bool>
        private let dismissEyedropper: ActionSlot<Void>
        private let toggleWithEraser: ActionSlot<Void>
        private let toggleWithPreviousTool: ActionSlot<Void>
        private let insertSticker: ActionSlot<Void>
        private let insertText: ActionSlot<Void>
        fileprivate var presentGallery: (() -> Void)?
        /// "Captions" in the sticker picker, where the editor offers it (the chat media editor).
        fileprivate var captionsActions: (canAdd: () -> Bool, add: () -> Void)?
        private let updateEntityView: ActionSlot<(UUID, Bool)>
        private let endEditingTextEntityView: ActionSlot<(UUID, Bool)>
        private let entityViewForEntity: (DrawingEntity) -> DrawingEntityView?
        private let present: (ViewController) -> Void
        private let isVideo: Bool
        
        private let cleanupPreparationDisposable = MetaDisposable()
        private var isPreparingCleanup = false
        private weak var cleanupProgressScreen: SaveProgressScreen?
        
        var currentMode: DrawingMode
        var drawingState: DrawingState
        var drawingViewState: DrawingView.NavigationState
        var currentColor: DrawingColor
        var selectedEntity: DrawingEntity?
        
        var lastSize: CGFloat = 0.5
        
        private let stickerPickerInputData: Promise<StickerPickerInput>
            
        init(
            context: AccountContext,
            existingStickerPickerInputData: Promise<StickerPickerInput>?,
            updateToolState: ActionSlot<DrawingToolState>,
            insertEntity: ActionSlot<DrawingEntity>,
            deselectEntity: ActionSlot<Void>,
            updateEntitiesPlayback: ActionSlot<Bool>,
            dismissEyedropper: ActionSlot<Void>,
            toggleWithEraser: ActionSlot<Void>,
            toggleWithPreviousTool: ActionSlot<Void>,
            insertSticker: ActionSlot<Void>,
            insertText: ActionSlot<Void>,
            presentGallery: (() -> Void)?,
            updateEntityView: ActionSlot<(UUID, Bool)>,
            endEditingTextEntityView: ActionSlot<(UUID, Bool)>,
            entityViewForEntity: @escaping (DrawingEntity) -> DrawingEntityView?,
            present: @escaping (ViewController) -> Void,
            isVideo: Bool)
        {
            self.context = context
            self.isVideo = isVideo
            self.updateToolState = updateToolState
            self.insertEntity = insertEntity
            self.deselectEntity = deselectEntity
            self.updateEntitiesPlayback = updateEntitiesPlayback
            self.dismissEyedropper = dismissEyedropper
            self.toggleWithEraser = toggleWithEraser
            self.toggleWithPreviousTool = toggleWithPreviousTool
            self.insertSticker = insertSticker
            self.insertText = insertText
            self.presentGallery = presentGallery
            self.updateEntityView = updateEntityView
            self.endEditingTextEntityView = endEditingTextEntityView
            self.entityViewForEntity = entityViewForEntity
            self.present = present
            
            self.currentMode = .drawing
            self.drawingState = .initial
            self.drawingViewState = DrawingView.NavigationState(canUndo: false, canRedo: false, canClear: false, canZoomOut: false, isDrawing: false)
            self.currentColor = self.drawingState.tools.first?.color ?? DrawingColor(rgb: 0xffffff)
            
            self.updateToolState.invoke(self.drawingState.currentToolState)
                        
            if let existingStickerPickerInputData {
                self.stickerPickerInputData = existingStickerPickerInputData
            } else {
                self.stickerPickerInputData = Promise<StickerPickerInput>()
                
                let stickerPickerInputData = self.stickerPickerInputData
                Queue.concurrentDefaultQueue().after(0.5, {
                    let emojiItems = EmojiPagerContentComponent.emojiInputData(
                        context: context,
                        animationCache: context.animationCache,
                        animationRenderer: context.animationRenderer,
                        isStandalone: false,
                        subject: .emoji,
                        hasTrending: false,
                        topReactionItems: [],
                        areUnicodeEmojiEnabled: true,
                        areCustomEmojiEnabled: true,
                        chatPeerId: context.account.peerId,
                        hasSearch: true,
                        forceHasPremium: true
                    )
                    
                    let stickerItems = EmojiPagerContentComponent.stickerInputData(
                        context: context,
                        animationCache: context.animationCache,
                        animationRenderer: context.animationRenderer,
                        stickerNamespaces: [Namespaces.ItemCollection.CloudStickerPacks],
                        stickerOrderedItemListCollectionIds: [Namespaces.OrderedItemList.CloudSavedStickers, Namespaces.OrderedItemList.CloudRecentStickers, Namespaces.OrderedItemList.CloudAllPremiumStickers],
                        chatPeerId: context.account.peerId,
                        hasSearch: true,
                        hasTrending: true,
                        forceHasPremium: true
                    )
                                        
                    let signal = combineLatest(queue: .mainQueue(),
                                               emojiItems,
                                               stickerItems
                    ) |> map { emoji, stickers -> StickerPickerInput in
                        return StickerPickerInputData(emoji: emoji, stickers: stickers, gifs: nil)
                    }
                    
                    stickerPickerInputData.set(signal)
                })
            }
            
            super.init()
            
            self.loadToolState()
            
            self.toggleWithEraser.connect { [weak self] _ in
                if let self {
                    if self.drawingState.selectedTool == .eraser {
                        self.updateSelectedTool(self.nextToEraserTool)
                    } else {
                        self.updateSelectedTool(.eraser)
                    }
                }
            }
            
            self.toggleWithPreviousTool.connect { [weak self] _ in
                if let self {
                    self.updateSelectedTool(self.previousTool)
                }
            }
            
            self.insertText.connect { [weak self] _ in
                if let self {
                    self.addTextEntity()
                }
            }
            
            self.insertSticker.connect { [weak self] _ in
                if let self {
                    self.presentStickerPicker()
                }
            }
        }
        
        deinit {
            self.cleanupPreparationDisposable.dispose()
        }
        
        func loadToolState() {
            let _ = (self.context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.drawingSettings])
            |> take(1)
            |> deliverOnMainQueue).start(next: { [weak self] sharedData in
                guard let strongSelf = self else {
                    return
                }
                if let drawingSettings = sharedData.entries[ApplicationSpecificSharedDataKeys.drawingSettings]?.get(DrawingSettings.self) {
                    strongSelf.drawingState = strongSelf.drawingState.withUpdatedTools(drawingSettings.tools)
                    strongSelf.currentColor = strongSelf.drawingState.currentToolState.color ?? strongSelf.currentColor
                    strongSelf.updated(transition: .immediate)
                    strongSelf.updateToolState.invoke(strongSelf.drawingState.currentToolState)
                }
            })
        }
        
        func saveToolState() {
            let tools = self.drawingState.tools
            let _ = (self.context.sharedContext.accountManager.transaction { transaction -> Void in
                transaction.updateSharedData(ApplicationSpecificSharedDataKeys.drawingSettings, { _ in
                    return EnginePreferencesEntry(DrawingSettings(tools: tools, colors: []))
                })
            }).start()
        }
                
        private var currentToolState: DrawingToolState {
            return self.drawingState.toolState(for: self.drawingState.selectedTool)
        }
        
        func updateColor(_ color: DrawingColor, animated: Bool = false) {
            self.currentColor = color
            if let selectedEntity = self.selectedEntity, let selectedEntityView = self.entityViewForEntity(selectedEntity) {
                if let textEntity = selectedEntity as? DrawingTextEntity, let textEntityView = selectedEntityView as? DrawingTextEntityView {
                    textEntity.setColor(color, range: textEntityView.selectedRange)
                    textEntityView.update(animated: false, keepSelectedRange: true)
                } else {
                    selectedEntity.color = color
                    selectedEntityView.update(animated: false)
                }
            } else {
                self.drawingState = self.drawingState.withUpdatedColor(color)
                self.updateToolState.invoke(self.drawingState.currentToolState)
            }
            self.updated(transition: animated ? .easeInOut(duration: 0.2) : .immediate)
        }
        
        var previousTool: DrawingToolState.Key = .eraser
        var nextToEraserTool: DrawingToolState.Key = .pen
        
        func updateSelectedTool(_ tool: DrawingToolState.Key, update: Bool = true) {
            if self.selectedEntity != nil {
                self.skipSelectedEntityUpdate = true
                self.updateCurrentMode(.drawing, update: false)
                self.skipSelectedEntityUpdate = false
            }
            
            if tool != self.drawingState.selectedTool {
                if self.drawingState.selectedTool == .eraser {
                    self.nextToEraserTool = tool
                } else if tool == .eraser {
                    self.nextToEraserTool = self.drawingState.selectedTool
                }
                self.previousTool = self.drawingState.selectedTool
            }
            
            self.drawingState = self.drawingState.withUpdatedSelectedTool(tool)
            self.currentColor = self.drawingState.currentToolState.color ?? self.currentColor
            self.updateToolState.invoke(self.drawingState.currentToolState)
            if update {
                self.updated(transition: .easeInOut(duration: 0.2))
            }
            
            self.prepareCleanupIfNeeded()
        }
        
        private func prepareCleanupIfNeeded() {
            #if DEBUG
            guard #available(iOS 17.0, *), !self.isVideo, self.drawingState.selectedTool == .eraser, ImageInpainter.shared == nil, !self.isPreparingCleanup else {
                return
            }
            self.isPreparingCleanup = true
            let signal = imageInpaintingAvailability(context: self.context)
            |> mapToSignal { availability -> Signal<(ImageInpaintingAvailability, Bool), NoError> in
                if case .available = availability {
                    return ImageInpainter.loadShared()
                    |> map { inpainter in
                        return (availability, inpainter != nil)
                    }
                } else {
                    return .single((availability, false))
                }
            }
            |> deliverOnMainQueue
            self.cleanupPreparationDisposable.set(signal.start(next: { [weak self] availability, isLoaded in
                guard let self else {
                    return
                }
                let text = "Downloading Model"
                switch availability {
                case let .progress(progress):
                    if let screen = self.cleanupProgressScreen {
                        screen.content = .progress(text, progress)
                    } else {
                        let screen = SaveProgressScreen(context: self.context, content: .progress(text, progress))
                        screen.cancelled = { [weak self] in
                            guard let self else {
                                return
                            }
                            self.cleanupProgressScreen = nil
                            self.isPreparingCleanup = false
                            self.cleanupPreparationDisposable.set(nil)
                            if self.drawingState.selectedTool == .eraser {
                                self.updateSelectedTool(.pen)
                            }
                        }
                        self.present(screen)
                        self.cleanupProgressScreen = screen
                    }
                case .available, .unavailable:
                    self.isPreparingCleanup = false
                    if isLoaded {
                        self.cleanupProgressScreen?.content = .completion("Cleanup Model Ready", icon: .succeeded)
                    } else {
                        self.cleanupProgressScreen?.dismiss()
                        if self.drawingState.selectedTool == .eraser {
                            self.updateSelectedTool(.pen)
                        }
                    }
                    self.cleanupProgressScreen = nil
                }
            }))
            #endif
        }
        
        func updateBrushSize(_ size: CGFloat) {
            if let selectedEntity = self.selectedEntity {
                if let textEntity = selectedEntity as? DrawingTextEntity {
                    textEntity.fontSize = size
                } else if let captionsEntity = selectedEntity as? DrawingCaptionsEntity {
                    captionsEntity.payload.fontSize = size
                } else {
                    selectedEntity.lineWidth = size
                }
                self.updateEntityView.invoke((selectedEntity.uuid, false))
            } else {
                self.drawingState = self.drawingState.withUpdatedSize(size)
                self.updateToolState.invoke(self.drawingState.currentToolState)
            }
            self.updated(transition: .immediate)
        }
                
        func updateDrawingState(_ state: DrawingView.NavigationState) {
            self.drawingViewState = state
            self.updated(transition: .easeInOut(duration: 0.2))
        }
        
        var skipSelectedEntityUpdate = false
        func updateSelectedEntity(_ entity: DrawingEntity?) {
            self.dismissEyedropper.invoke(Void())
            
            self.selectedEntity = entity
            if let entity = entity {
                if !entity.color.isClear {
                    self.currentColor = entity.color
                }
                if entity is DrawingStickerEntity {
                    self.currentMode = .sticker
                } else if entity is DrawingTextEntity {
                    self.currentMode = .text
                } else {
                    self.currentMode = .drawing
                }
            } else {
                self.currentMode = .drawing
                self.currentColor = self.drawingState.currentToolState.color ?? self.currentColor
            }
            if !self.skipSelectedEntityUpdate {
                self.updated(transition: .easeInOut(duration: 0.2))
            }
        }
        
        func presentShapePicker(_ sourceView: UIView) {
            let strings = self.context.sharedContext.currentPresentationData.with { $0 }.strings
            
            let items: [ContextMenuItem] = [
                .action(
                    ContextMenuActionItem(
                        text: strings.Paint_Rectangle,
                        icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Media Editor/ShapeRectangle"), color: theme.contextMenu.primaryColor)},
                        action: { [weak self] f in
                            f.dismissWithResult(.default)
                            if let strongSelf = self {
                                strongSelf.insertEntity.invoke(DrawingSimpleShapeEntity(shapeType: .rectangle, drawType: .stroke, color: strongSelf.currentColor, lineWidth: 0.15))
                            }
                        }
                    )
                ),
                .action(
                    ContextMenuActionItem(
                        text: strings.Paint_Ellipse,
                        icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Media Editor/ShapeEllipse"), color: theme.contextMenu.primaryColor)},
                        action: { [weak self] f in
                            f.dismissWithResult(.default)
                            if let strongSelf = self {
                                strongSelf.insertEntity.invoke(DrawingSimpleShapeEntity(shapeType: .ellipse, drawType: .stroke, color: strongSelf.currentColor, lineWidth: 0.15))
                            }
                        }
                    )
                ),
                .action(
                    ContextMenuActionItem(
                        text: strings.Paint_Bubble,
                        icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Media Editor/ShapeBubble"), color: theme.contextMenu.primaryColor)},
                        action: { [weak self] f in
                            f.dismissWithResult(.default)
                            if let strongSelf = self {
                                strongSelf.insertEntity.invoke(DrawingBubbleEntity(drawType: .stroke, color: strongSelf.currentColor, lineWidth: 0.15))
                            }
                        }
                    )
                ),
                .action(
                    ContextMenuActionItem(
                        text: strings.Paint_Star,
                        icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Media Editor/ShapeStar"), color: theme.contextMenu.primaryColor)},
                        action: { [weak self] f in
                            f.dismissWithResult(.default)
                            if let strongSelf = self {
                                strongSelf.insertEntity.invoke(DrawingSimpleShapeEntity(shapeType: .star, drawType: .stroke, color: strongSelf.currentColor, lineWidth: 0.15))
                            }
                        }
                    )
                ),
                .action(
                    ContextMenuActionItem(
                        text: strings.Paint_Arrow,
                        icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Media Editor/ShapeArrow"), color: theme.contextMenu.primaryColor)},
                        action: { [weak self] f in
                            f.dismissWithResult(.default)
                            if let strongSelf = self {
                                strongSelf.insertEntity.invoke(DrawingVectorEntity(type: .oneSidedArrow, color: strongSelf.currentColor, lineWidth: 0.3))
                            }
                        }
                    )
                )
            ]
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }.withUpdated(theme: defaultDarkPresentationTheme)
            let contextController = makeContextController(presentationData: presentationData, source: .reference(ReferenceContentSource(sourceView: sourceView, contentArea: mainWindowScreenBounds, customPosition: CGPoint(x: 7.0, y: 3.0))), items: .single(ContextController.Items(content: .list(items))))
            self.present(contextController)
        }
        
        func updateCurrentMode(_ mode: DrawingMode, update: Bool = true) {
            self.currentMode = mode
            if let selectedEntity = self.selectedEntity {
                if selectedEntity is DrawingStickerEntity || selectedEntity is DrawingTextEntity {
                    self.deselectEntity.invoke(Void())
                }
            }
            if update {
                self.updated(transition: .easeInOut(duration: 0.2))
            }
        }
        
        func addTextEntity() {
            let textEntity = DrawingTextEntity(text: NSAttributedString(), style: .filled, animation: .none, font: .sanFrancisco, alignment: .center, fontSize: 1.0, color: DrawingColor(color: .white))
            self.insertEntity.invoke(textEntity)
        }
        
        func presentStickerPicker() {
            self.currentMode = .sticker
            
            self.updateEntitiesPlayback.invoke(false)
            let controller = StickerPickerScreen(context: self.context, inputData: self.stickerPickerInputData.get(), forceDark: true, hasInteractiveStickers: false)
            if let presentGallery = self.presentGallery {
                controller.presentGallery = presentGallery
            }
            if let captionsActions = self.captionsActions {
                controller.hasCaptions = captionsActions.canAdd()
                controller.addCaptions = { [weak self, weak controller] in
                    controller?.dismiss(animated: true)
                    self?.updateEntitiesPlayback.invoke(true)
                    captionsActions.add()
                }
            }
            controller.completion = { [weak self] content in
                self?.updateEntitiesPlayback.invoke(true)
                
                if let content {
                    let stickerEntity = DrawingStickerEntity(content: content)
                    self?.insertEntity.invoke(stickerEntity)
                } else {
                    self?.updateCurrentMode(.drawing)
                }
                return true
            }
            self.present(controller)
            self.updated(transition: .easeInOut(duration: 0.2))
        }
    }
    
    func makeState() -> State {
        return State(
            context: self.context,
            existingStickerPickerInputData: self.existingStickerPickerInputData,
            updateToolState: self.updateToolState,
            insertEntity: self.insertEntity,
            deselectEntity: self.deselectEntity,
            updateEntitiesPlayback: self.updateEntitiesPlayback,
            dismissEyedropper: self.dismissEyedropper,
            toggleWithEraser: self.toggleWithEraser,
            toggleWithPreviousTool: self.toggleWithPreviousTool,
            insertSticker: self.insertSticker,
            insertText: self.insertText,
            presentGallery: self.presentGallery,
            updateEntityView: self.updateEntityView,
            endEditingTextEntityView: self.endEditingTextEntityView,
            entityViewForEntity: self.entityViewForEntity,
            present: self.present,
            isVideo: self.isVideo
        )
    }
    
    static var body: Body {
        let topGradient = Child(BlurredGradientComponent.self)
        let bottomGradient = Child(BlurredGradientComponent.self)

        let undoButton = Child(GlassBarButtonComponent.self)
        let redoButton = Child(GlassBarButtonComponent.self)
        let clearAllButton = Child(GlassBarButtonComponent.self)
        let topButtons = Child(GlassControlPanelComponent.self)
        
        let tools = Child(ToolsComponent.self)
        let mode = Child(ModeComponent.self)
        
        let colorButton = Child(ColorSwatchComponent.self)
        
        let textSettings = Child(TextSettingsComponent.self)
        
        let swatch1Button = Child(ColorSwatchComponent.self)
        let swatch2Button = Child(ColorSwatchComponent.self)
        let swatch3Button = Child(ColorSwatchComponent.self)
        let swatch4Button = Child(ColorSwatchComponent.self)
        let swatch5Button = Child(ColorSwatchComponent.self)
        let swatch6Button = Child(ColorSwatchComponent.self)
        let swatch7Button = Child(ColorSwatchComponent.self)
        let swatch8Button = Child(ColorSwatchComponent.self)
        
        let addButton = Child(Button.self)

        let backButton = Child(GlassBarButtonComponent.self)
        let doneButton = Child(GlassBarButtonComponent.self)
        
        let textSize = Child(TextSizeSliderComponent.self)
        
        let presetColors: [DrawingColor] = [
            DrawingColor(rgb: 0xff453a),
            DrawingColor(rgb: 0xff8a00),
            DrawingColor(rgb: 0xffd60a),
            DrawingColor(rgb: 0x34c759),
            DrawingColor(rgb: 0x63e6e2),
            DrawingColor(rgb: 0x0a84ff),
            DrawingColor(rgb: 0xbf5af2),
            DrawingColor(rgb: 0xffffff)
        ]
        
        return { context in
            let environment = context.environment[ViewControllerComponentContainer.Environment.self].value
            let component = context.component
            let state = context.state
            let controller = environment.controller
            
            let strings = environment.strings
                        
            let previewBrushSize = component.previewBrushSize
            let performAction = component.performAction
            let dismissEyedropper = component.dismissEyedropper
            
            let apply = component.apply
            let dismiss = component.dismiss
            
            let presentColorPicker = component.presentColorPicker
            let presentFastColorPicker = component.presentFastColorPicker
            let updateFastColorPickerPan = component.updateFastColorPickerPan
            let dismissFastColorPicker = component.dismissFastColorPicker
            let presentFontPicker = component.presentFontPicker
            
            let updateEntityView = component.updateEntityView
            let endEditingTextEntityView = component.endEditingTextEntityView
            
            state.presentGallery = component.presentGallery
            state.captionsActions = component.captionsActions
            
            component.updateState.connect { [weak state] updatedState in
                state?.updateDrawingState(updatedState)
            }
            component.updateColor.connect { [weak state] color in
                if let state = state {
                    if [.eraser, .blur].contains(state.drawingState.selectedTool) || state.selectedEntity is DrawingStickerEntity {
                        state.updateSelectedTool(.pen, update: false)
                        state.updateColor(color, animated: true)
                    } else {
                        state.updateColor(color)
                    }
                    
                }
            }
            component.updateSelectedEntity.connect { [weak state] entity in
                state?.updateSelectedEntity(entity)
            }
            component.externalAction.connect { [weak state] action in
                guard let state else {
                    return
                }
                switch action {
                case .apply:
                    dismissEyedropper.invoke(Void())
                    state.saveToolState()
                    apply.invoke(Void())
                case .dismiss:
                    dismissEyedropper.invoke(Void())
                    state.saveToolState()
                    dismiss.invoke(Void())
                case let .mode(mode):
                    dismissEyedropper.invoke(Void())
                    switch mode {
                    case .drawing:
                        state.updateCurrentMode(.drawing)
                    case .sticker:
                        state.presentStickerPicker()
                    case .text:
                        state.addTextEntity()
                    }
                }
            }
            component.requestPresentColorPicker.connect { [weak state] _ in
                if let state = state {
                    presentColorPicker(state.currentColor)
                }
            }
            
            var controlsAreVisible = true
            if state.drawingViewState.isDrawing || component.isInteractingWithEntities {
                controlsAreVisible = false
            }
            // Selected captions put their own style panel on the colour row (`DrawingScreen.Node`'s
            // `captionsSettingsContainer`): the colours and the pens give way to it.
            let colorControlsAreVisible = controlsAreVisible && !(component.sourceHint == .chatMediaEditor && state.selectedEntity is DrawingCaptionsEntity)
                             
            var controlsBottomInset: CGFloat = 0.0
            let previewSize: CGSize
            var previewTopInset: CGFloat = environment.statusBarHeight + 5.0
            if case .regular = environment.metrics.widthClass {
                let previewHeight = context.availableSize.height - previewTopInset - 75.0
                previewSize = CGSize(width: floorToScreenPixels(previewHeight / 1.77778), height: previewHeight)
            } else {
                previewSize = CGSize(width: context.availableSize.width, height: floorToScreenPixels(context.availableSize.width * 1.77778))
                if context.availableSize.height < previewSize.height + 30.0 {
                    previewTopInset = 0.0
                    controlsBottomInset = -50.0
                }
            }
            // Clamped like the story editor's: a 9:16 preview much taller than the screen (iPhone Duo's unfolded
            // screen in portrait, 238pt over) would otherwise put the bottom bar below the screen. There the bar also
            // takes the editor's offset, so it does not move when drawing opens over the editor.
            let unclampedPreviewBottomInset = context.availableSize.height - previewSize.height - previewTopInset
            var bottomPanelLift: CGFloat = 0.0
            if unclampedPreviewBottomInset < 0.0 {
                controlsBottomInset = -62.0
                if environment.navigationBarTrailingButtonsInset > 0.0 {
                    // Beside a status island the bottom bar mirrors the top row: its 44pt buttons centred as far above
                    // the bottom edge as the top row's are below the top one (compact status height + 31). The rows
                    // above it move up with it.
                    let mirroredControlsBottomInset = -(environment.statusBarHeight + 31.0 + 30.0)
                    bottomPanelLift = max(0.0, controlsBottomInset - mirroredControlsBottomInset)
                    controlsBottomInset -= bottomPanelLift
                } else {
                    // Elsewhere (folded) the editor's bar is 62pt above the home indicator; so is this one, and the rows
                    // above it move up with it.
                    bottomPanelLift = environment.safeInsets.bottom
                    controlsBottomInset -= bottomPanelLift
                }
            }
            var cameraRowBarMinY: CGFloat?
            if component.sourceHint == .storyEditor, mediaEditorStoryBottomControlsAlignWithCameraRow(deviceMetrics: environment.deviceMetrics, isTablet: environment.metrics.isTablet, hasReservedCorners: environment.reservedCorners != .none) {
                cameraRowBarMinY = mediaEditorStoryCameraRowBottomControlsGeometry(size: context.availableSize, homeIndicatorInset: environment.safeInsets.bottom).panelFrame.minY
            }
            let previewBottomInset = max(0.0, unclampedPreviewBottomInset)
            
            var topInset = environment.safeInsets.top + 31.0
            if component.sourceHint == .storyEditor {
                topInset = previewTopInset + 31.0
            } else if component.sourceHint == .chatMediaEditor {
                topInset = max(environment.safeInsets.top, environment.fullStatusBarHeight) + 31.0
            }
            if environment.navigationBarTrailingButtonsInset > 0.0 {
                // iPhone Duo unfolded portrait: the top row sits on the status island's clock line, as a navigation
                // bar beside the island does (its right group stops left of the island, see topTrailingInset).
                topInset = environment.statusBarHeight + 31.0
            }

            let bottomInset: CGFloat = environment.inputHeight > 0.0 ? environment.inputHeight : 145.0
            
            // The bottom controls span iPhone Duo's side strip; they keep clear only of a corner block at the bottom.
            let bottomEdgeInsets = environment.bottomEdgeSideInsets()
            var leftEdge: CGFloat = bottomEdgeInsets.left
            var rightEdge: CGFloat = context.availableSize.width - bottomEdgeInsets.right
            var availableWidth = context.availableSize.width
            if case .regular = environment.metrics.widthClass {
                availableWidth = 430.0
                leftEdge = floorToScreenPixels((context.availableSize.width - availableWidth) / 2.0)
                rightEdge = floorToScreenPixels((context.availableSize.width - availableWidth) / 2.0) + availableWidth
            }
            // The bottom control bars center between the edges: the screen's center unless a corner block of iPhone
            // Duo's strip reaches the bottom (folded landscape-left), where they keep to the band and narrow by the strip.
            let controlsCenterX = (leftEdge + rightEdge) / 2.0
            // iPhone Duo unfolded portrait: the top row's right buttons stop left of the status island, which stays on
            // screen while the editor hides the status bar; 0 elsewhere.
            let topTrailingInset = environment.navigationBarTrailingButtonsInset
            let controlsStripInset: CGFloat = environment.safeInsets.left != environment.safeInsets.right ? environment.safeInsets.left + environment.safeInsets.right : 0.0
            let bottomControlsStripInset: CGFloat = environment.safeInsets.left != environment.safeInsets.right ? bottomEdgeInsets.left + bottomEdgeInsets.right : 0.0
            
            if component.sourceHint != .storyEditor {
                let topGradient = topGradient.update(
                    component: BlurredGradientComponent(
                        position: .top,
                        tag: topGradientTag
                    ),
                    availableSize: CGSize(width: context.availableSize.width, height: topInset + 15.0),
                    transition: .immediate
                )
                context.add(topGradient
                    .position(CGPoint(x: context.availableSize.width / 2.0, y: topGradient.size.height / 2.0))
                )
            }
            
            let bottomGradient = bottomGradient.update(
                component: BlurredGradientComponent(
                    position: .bottom,
                    tag: bottomGradientTag
                    
                ),
                availableSize: CGSize(width: context.availableSize.width, height: 155.0),
                transition: .immediate
            )
            context.add(bottomGradient
                .position(CGPoint(x: context.availableSize.width / 2.0, y: context.availableSize.height - bottomGradient.size.height / 2.0))
                .opacity(controlsAreVisible ? 1.0 : 0.0)
            )
            
            var additionalBottomInset: CGFloat = 0.0
            if component.sourceHint == .storyEditor {
                additionalBottomInset = max(0.0, previewBottomInset - environment.safeInsets.bottom - 49.0) + bottomPanelLift
                if let cameraRowBarMinY {
                    let swatchRowBottomOffset: CGFloat = 57.0
                    let swatchRowToBottomControlsSpacing: CGFloat = 16.0
                    additionalBottomInset = context.availableSize.height - environment.safeInsets.bottom - swatchRowBottomOffset - (cameraRowBarMinY - swatchRowToBottomControlsSpacing)
                }
            } else {
                additionalBottomInset = 8.0
            }
            
            if let textEntity = state.selectedEntity as? DrawingTextEntity {
                let textSettings = textSettings.update(
                    component: TextSettingsComponent(
                        color: nil,
                        style: DrawingTextStyle(style: textEntity.style),
                        animation: DrawingTextAnimation(animation: textEntity.animation),
                        alignment: DrawingTextAlignment(alignment: textEntity.alignment),
                        font: DrawingTextFont(font: textEntity.font),
                        isEmojiKeyboard: false,
                        tag: textSettingsTag,
                        fontTag: fontTag,
                        toggleStyle: { [weak state, weak textEntity] in
                            guard let textEntity = textEntity else {
                                return
                            }
                            var nextStyle: DrawingTextEntity.Style
                            switch textEntity.style {
                            case .regular:
                                nextStyle = .filled
                            case .filled:
                                nextStyle = .semi
                            case .semi:
                                nextStyle = .regular
                            case .stroke:
                                nextStyle = .regular
                            case .blur:
                                nextStyle = .regular
                            }
                            textEntity.style = nextStyle
                            updateEntityView.invoke((textEntity.uuid, false))
                            state?.updated(transition: .easeInOut(duration: 0.2))
                        },
                        toggleAnimation: { [weak state, weak textEntity] in
                            guard let textEntity = textEntity else {
                                return
                            }
                            var nextAnimation: DrawingTextEntity.Animation
                            switch textEntity.animation {
                            case .none:
                                nextAnimation = .typing
                            case .typing:
                                nextAnimation = .wiggle
                            case .wiggle:
                                nextAnimation = .zoomIn
                            case .zoomIn:
                                nextAnimation = .none
                            }
                            textEntity.animation = nextAnimation
                            updateEntityView.invoke((textEntity.uuid, false))
                            state?.updated(transition: .easeInOut(duration: 0.2))
                        },
                        toggleAlignment: { [weak state, weak textEntity] in
                            guard let textEntity = textEntity else {
                                return
                            }
                            var nextAlignment: DrawingTextEntity.Alignment
                            switch textEntity.alignment {
                            case .left:
                                nextAlignment = .center
                            case .center:
                                nextAlignment = .right
                            case .right:
                                nextAlignment = .left
                            }
                            textEntity.alignment = nextAlignment
                            updateEntityView.invoke((textEntity.uuid, false))
                            state?.updated(transition: .easeInOut(duration: 0.2))
                        },
                        presentFontPicker: {
                            if let controller = controller() as? DrawingScreen, let buttonView = controller.node.componentHost.findTaggedView(tag: fontTag) {
                                presentFontPicker(buttonView)
                            }
                        },
                        toggleKeyboard: nil
                    ),
                    availableSize: CGSize(width: availableWidth - 84.0 - bottomControlsStripInset, height: 44.0),
                    transition: context.transition
                )
                context.add(textSettings
                    .position(CGPoint(x: controlsCenterX, y: context.availableSize.height - environment.safeInsets.bottom - textSettings.size.height / 2.0 - 89.0 - additionalBottomInset))
                    .appear(ComponentTransition.Appear({ _, view, transition in
                        if let view = view as? TextSettingsComponent.View, !transition.animation.isImmediate {
                            view.animateIn()
                        }
                    }))
                    .disappear(ComponentTransition.Disappear({ view, transition, completion in
                        if let view = view as? TextSettingsComponent.View, !transition.animation.isImmediate {
                            view.animateOut(completion: completion)
                        } else {
                            completion()
                        }
                    }))
                    .opacity(controlsAreVisible ? 1.0 : 0.0)
                )
            }
            
            let rightButtonPosition = rightEdge - 28.0
            var offsetX: CGFloat = leftEdge + 28.0
            let delta: CGFloat = (rightButtonPosition - offsetX) / 7.0
            
            let applySwatchColor: (DrawingColor) -> Void = { [weak state] color in
                dismissEyedropper.invoke(Void())
                if let state = state {
                    if [.eraser, .blur].contains(state.drawingState.selectedTool) || state.selectedEntity is DrawingStickerEntity {
                        state.updateSelectedTool(.pen, update: false)
                    }
                    state.updateColor(color, animated: true)
                }
            }
            
            var currentColor: DrawingColor? = state.currentColor
            if [.eraser, .blur].contains(state.drawingState.selectedTool) || state.selectedEntity is DrawingStickerEntity {
                currentColor = nil
            }
            
            var delay: Double = 0.0
            let swatch1Button = swatch1Button.update(
                component: ColorSwatchComponent(
                    type: .pallete(currentColor == presetColors[0]),
                    color: presetColors[0],
                    tag: color1Tag,
                    action: {
                        applySwatchColor(presetColors[0])
                    }
                ),
                availableSize: CGSize(width: 24.0, height: 24.0),
                transition: context.transition
            )
            context.add(swatch1Button
                .position(CGPoint(x: offsetX, y: context.availableSize.height - environment.safeInsets.bottom - swatch1Button.size.height / 2.0 - 57.0 - additionalBottomInset))
                .appear(ComponentTransition.Appear { _, view, transition in
                    transition.animateScale(view: view, from: 0.1, to: 1.0)
                    transition.animateAlpha(view: view, from: 0.0, to: 1.0)
                })
                .disappear(ComponentTransition.Disappear { view, transition, completion in
                    transition.setScale(view: view, scale: 0.1)
                    transition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                        completion()
                    })
                })
                .opacity(colorControlsAreVisible ? 1.0 : 0.0)
            )
            offsetX += delta
        
            let swatch2Button = swatch2Button.update(
                component: ColorSwatchComponent(
                    type: .pallete(currentColor == presetColors[1]),
                    color: presetColors[1],
                    tag: color2Tag,
                    action: {
                        applySwatchColor(presetColors[1])
                    }
                ),
                availableSize: CGSize(width: 24.0, height: 24.0),
                transition: context.transition
            )
            context.add(swatch2Button
                .position(CGPoint(x: offsetX, y: context.availableSize.height - environment.safeInsets.bottom - swatch2Button.size.height / 2.0 - 57.0 - additionalBottomInset))
                .appear(ComponentTransition.Appear { _, view, transition in
                    transition.animateScale(view: view, from: 0.1, to: 1.0, delay: 0.025)
                    transition.animateAlpha(view: view, from: 0.0, to: 1.0, delay: 0.025)
                })
                .disappear(ComponentTransition.Disappear { view, transition, completion in
                    transition.setScale(view: view, scale: 0.1)
                    transition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                        completion()
                    })
                })
                .opacity(colorControlsAreVisible ? 1.0 : 0.0)
            )
            offsetX += delta
            
            let swatch3Button = swatch3Button.update(
                component: ColorSwatchComponent(
                    type: .pallete(currentColor == presetColors[2]),
                    color: presetColors[2],
                    tag: color3Tag,
                    action: {
                        applySwatchColor(presetColors[2])
                    }
                ),
                availableSize: CGSize(width: 24.0, height: 24.0),
                transition: context.transition
            )
            context.add(swatch3Button
                .position(CGPoint(x: offsetX, y: context.availableSize.height - environment.safeInsets.bottom - swatch3Button.size.height / 2.0 - 57.0 - additionalBottomInset))
                .appear(ComponentTransition.Appear { _, view, transition in
                    transition.animateScale(view: view, from: 0.1, to: 1.0, delay: 0.05)
                    transition.animateAlpha(view: view, from: 0.0, to: 1.0, delay: 0.05)
                })
                .disappear(ComponentTransition.Disappear { view, transition, completion in
                    transition.setScale(view: view, scale: 0.1)
                    transition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                        completion()
                    })
                })
                .opacity(colorControlsAreVisible ? 1.0 : 0.0)
            )
            offsetX += delta
            
            let swatch4Button = swatch4Button.update(
                component: ColorSwatchComponent(
                    type: .pallete(currentColor == presetColors[3]),
                    color: presetColors[3],
                    tag: color4Tag,
                    action: {
                        applySwatchColor(presetColors[3])
                    }
                ),
                availableSize: CGSize(width: 24.0, height: 24.0),
                transition: context.transition
            )
            context.add(swatch4Button
                .position(CGPoint(x: offsetX, y: context.availableSize.height - environment.safeInsets.bottom - swatch4Button.size.height / 2.0 - 57.0 - additionalBottomInset))
                .appear(ComponentTransition.Appear { _, view, transition in
                    transition.animateScale(view: view, from: 0.1, to: 1.0, delay: 0.075)
                    transition.animateAlpha(view: view, from: 0.0, to: 1.0, delay: 0.075)
                })
                .disappear(ComponentTransition.Disappear { view, transition, completion in
                    transition.setScale(view: view, scale: 0.1)
                    transition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                        completion()
                    })
                })
                .opacity(colorControlsAreVisible ? 1.0 : 0.0)
            )
            offsetX += delta
            
            let swatch5Button = swatch5Button.update(
                component: ColorSwatchComponent(
                    type: .pallete(currentColor == presetColors[4]),
                    color: presetColors[4],
                    tag: color5Tag,
                    action: {
                        applySwatchColor(presetColors[4])
                    }
                ),
                availableSize: CGSize(width: 24.0, height: 24.0),
                transition: context.transition
            )
            context.add(swatch5Button
                .position(CGPoint(x: offsetX, y: context.availableSize.height - environment.safeInsets.bottom - swatch5Button.size.height / 2.0 - 57.0 - additionalBottomInset))
                .appear(ComponentTransition.Appear { _, view, transition in
                    transition.animateScale(view: view, from: 0.1, to: 1.0, delay: 0.1)
                    transition.animateAlpha(view: view, from: 0.0, to: 1.0, delay: 0.1)
                })
                .disappear(ComponentTransition.Disappear { view, transition, completion in
                    transition.setScale(view: view, scale: 0.1)
                    transition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                        completion()
                    })
                })
                .opacity(colorControlsAreVisible ? 1.0 : 0.0)
            )
            offsetX += delta
            delay += 0.025
            
            let swatch6Button = swatch6Button.update(
                component: ColorSwatchComponent(
                    type: .pallete(currentColor == presetColors[5]),
                    color: presetColors[5],
                    tag: color6Tag,
                    action: {
                        applySwatchColor(presetColors[5])
                    }
                ),
                availableSize: CGSize(width: 24.0, height: 24.0),
                transition: context.transition
            )
            context.add(swatch6Button
                .position(CGPoint(x: offsetX, y: context.availableSize.height - environment.safeInsets.bottom - swatch6Button.size.height / 2.0 - 57.0 - additionalBottomInset))
                .appear(ComponentTransition.Appear { _, view, transition in
                    transition.animateScale(view: view, from: 0.1, to: 1.0, delay: 0.125)
                    transition.animateAlpha(view: view, from: 0.0, to: 1.0, delay: 0.125)
                })
                .disappear(ComponentTransition.Disappear { view, transition, completion in
                    transition.setScale(view: view, scale: 0.1)
                    transition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                        completion()
                    })
                })
                .opacity(colorControlsAreVisible ? 1.0 : 0.0)
            )
            offsetX += delta
            
            let swatch7Button = swatch7Button.update(
                component: ColorSwatchComponent(
                    type: .pallete(currentColor == presetColors[6]),
                    color: presetColors[6],
                    tag: color7Tag,
                    action: {
                        applySwatchColor(presetColors[6])
                    }
                ),
                availableSize: CGSize(width: 24.0, height: 24.0),
                transition: context.transition
            )
            context.add(swatch7Button
                .position(CGPoint(x: offsetX, y: context.availableSize.height - environment.safeInsets.bottom - swatch7Button.size.height / 2.0 - 57.0 - additionalBottomInset))
                .appear(ComponentTransition.Appear { _, view, transition in
                    transition.animateScale(view: view, from: 0.1, to: 1.0, delay: 0.15)
                    transition.animateAlpha(view: view, from: 0.0, to: 1.0, delay: 0.15)
                })
                .disappear(ComponentTransition.Disappear { view, transition, completion in
                    transition.setScale(view: view, scale: 0.1)
                    transition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                        completion()
                    })
                })
                .opacity(colorControlsAreVisible ? 1.0 : 0.0)
            )
            offsetX += delta
            
            let swatch8Button = swatch8Button.update(
                component: ColorSwatchComponent(
                    type: .pallete(currentColor == presetColors[7]),
                    color: presetColors[7],
                    tag: color8Tag,
                    action: {
                        applySwatchColor(presetColors[7])
                    }
                ),
                availableSize: CGSize(width: 24.0, height: 24.0),
                transition: context.transition
            )
            context.add(swatch8Button
                .position(CGPoint(x: offsetX, y: context.availableSize.height - environment.safeInsets.bottom - swatch7Button.size.height / 2.0 - 57.0 - additionalBottomInset))
                .appear(ComponentTransition.Appear { _, view, transition in
                    transition.animateScale(view: view, from: 0.1, to: 1.0, delay: 0.175)
                    transition.animateAlpha(view: view, from: 0.0, to: 1.0, delay: 0.175)
                })
                .disappear(ComponentTransition.Disappear { view, transition, completion in
                    transition.setScale(view: view, scale: 0.1)
                    transition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                        completion()
                    })
                })
                .opacity(colorControlsAreVisible ? 1.0 : 0.0)
            )
         
            if state.selectedEntity is DrawingStickerEntity || state.selectedEntity is DrawingTextEntity || state.selectedEntity is DrawingCaptionsEntity {
            } else {
                let tools = tools.update(
                    component: ToolsComponent(
                        state: component.isVideo || component.sourceHint == .storyEditor ? state.drawingState.forVideo() : state.drawingState,
                        isFocused: false,
                        tag: toolsTag,
                        toolPressed: { [weak state] tool in
                            dismissEyedropper.invoke(Void())
                            if let state = state {
                                state.updateSelectedTool(tool)
                            }
                        },
                        toolResized: { [weak state] _, size in
                            dismissEyedropper.invoke(Void())
                            state?.updateBrushSize(size)
                            if state?.selectedEntity == nil {
                                previewBrushSize.invoke(size)
                            }
                        },
                        sizeReleased: {
                            previewBrushSize.invoke(nil)
                        }
                    ),
                    availableSize: CGSize(width: availableWidth - bottomEdgeInsets.left - bottomEdgeInsets.right, height: 120.0),
                    transition: context.transition
                )
                context.add(tools
                    .position(CGPoint(x: controlsCenterX, y: context.availableSize.height - environment.safeInsets.bottom - tools.size.height / 2.0 - 78.0 - additionalBottomInset))
                    .appear(ComponentTransition.Appear({ _, view, transition in
                        if let view = view as? ToolsComponent.View, !transition.animation.isImmediate {
                            view.animateIn(completion: {})
                        }
                    }))
                    .disappear(ComponentTransition.Disappear({ view, transition, completion in
                        if let view = view as? ToolsComponent.View, !transition.animation.isImmediate {
                            view.animateOut(completion: completion)
                        } else {
                            completion()
                        }
                    }))
                    .opacity(controlsAreVisible ? 1.0 : 0.0)
                )
            }
            
            var hasTopButtons = false
            var centerItems: [GlassControlGroupComponent.Item] = []
            if let entity = state.selectedEntity {
                var isFilled: Bool?
                if let entity = entity as? DrawingSimpleShapeEntity {
                    isFilled = entity.drawType == .fill
                } else if let entity = entity as? DrawingBubbleEntity {
                    isFilled = entity.drawType == .fill
                } else if let _ = entity as? DrawingVectorEntity {
                    isFilled = false
                }
                
                var hasFlip = false
                if state.selectedEntity is DrawingBubbleEntity || state.selectedEntity is DrawingStickerEntity {
                    hasFlip = true
                }
                
                hasTopButtons = isFilled != nil || hasFlip
                
                if controlsAreVisible {
                    if let isFilled = isFilled {
                        centerItems.append(GlassControlGroupComponent.Item(
                            id: AnyHashable("fill"),
                            content: .customIcon(id: AnyHashable("fill"), component: AnyComponent(
                                Image(image: state.image(isFilled ? .fill : .stroke), size: CGSize(width: 30.0, height: 30.0))
                            ), insets: .zero),
                            action: { [weak state] in
                                guard let state = state else {
                                    return
                                }
                                if let entity = state.selectedEntity as? DrawingSimpleShapeEntity {
                                    if case .fill = entity.drawType {
                                        entity.drawType = .stroke
                                    } else {
                                        entity.drawType = .fill
                                    }
                                    updateEntityView.invoke((entity.uuid, false))
                                } else if let entity = state.selectedEntity as? DrawingBubbleEntity {
                                    if case .fill = entity.drawType {
                                        entity.drawType = .stroke
                                    } else {
                                        entity.drawType = .fill
                                    }
                                    updateEntityView.invoke((entity.uuid, false))
                                } else if let entity = state.selectedEntity as? DrawingVectorEntity {
                                    if case .oneSidedArrow = entity.type {
                                        entity.type = .twoSidedArrow
                                    } else if case .twoSidedArrow = entity.type {
                                        entity.type = .line
                                    } else {
                                        entity.type = .oneSidedArrow
                                    }
                                    updateEntityView.invoke((entity.uuid, false))
                                }
                                state.updated(transition: .easeInOut(duration: 0.2))
                            }
                        ))
                    }

                    if hasFlip {
                        centerItems.append(GlassControlGroupComponent.Item(
                            id: AnyHashable("flip"),
                            content: .customIcon(id: AnyHashable("flip"), component: AnyComponent(
                                Image(image: state.image(.flip), size: CGSize(width: 30.0, height: 30.0))
                            ), insets: .zero),
                            action: { [weak state] in
                                guard let state = state else {
                                    return
                                }
                                if let entity = state.selectedEntity as? DrawingBubbleEntity {
                                    var updatedTailPosition = entity.tailPosition
                                    updatedTailPosition.x = 1.0 - updatedTailPosition.x
                                    entity.tailPosition = updatedTailPosition
                                    updateEntityView.invoke((entity.uuid, false))
                                } else if let entity = state.selectedEntity as? DrawingStickerEntity {
                                    entity.mirrored = !entity.mirrored
                                    updateEntityView.invoke((entity.uuid, true))
                                }
                                state.updated(transition: .easeInOut(duration: 0.2))
                            }
                        ))
                    }
                }
            }
            
            var sizeSliderVisible = false
            var isEditingText = false
            var sizeValue: CGFloat?
            if let textEntity = state.selectedEntity as? DrawingTextEntity, let entityView = component.entityViewForEntity(textEntity) as? DrawingTextEntityView {
                sizeSliderVisible = true
                isEditingText = entityView.isEditing
                sizeValue = textEntity.fontSize
            } else if let captionsEntity = state.selectedEntity as? DrawingCaptionsEntity {
                sizeSliderVisible = true
                sizeValue = captionsEntity.payload.fontSize
            } else {
                if state.selectedEntity == nil || !(state.selectedEntity is DrawingStickerEntity) {
                    sizeSliderVisible = true
                    if state.selectedEntity == nil {
                        sizeValue = state.drawingState.currentToolState.size
                    } else if let entity = state.selectedEntity {
                        if let entity = entity as? DrawingSimpleShapeEntity {
                            sizeSliderVisible = entity.drawType == .stroke
                        } else if let entity = entity as? DrawingBubbleEntity {
                            sizeSliderVisible = entity.drawType == .stroke
                        }
                        sizeValue = entity.lineWidth
                    }
                }
                if state.drawingViewState.canZoomOut && !hasTopButtons && controlsAreVisible {
                    centerItems.append(GlassControlGroupComponent.Item(
                        id: AnyHashable("zoomOut"),
                        content: .customIcon(id: AnyHashable("zoomOut"), component: AnyComponent(
                            HStack([
                                AnyComponentWithIdentity(id: "icon", component: AnyComponent(
                                    Image(image: state.image(.zoomOut), size: CGSize(width: 24.0, height: 24.0))
                                )),
                                AnyComponentWithIdentity(id: "label", component: AnyComponent(
                                    Text(text: environment.strings.Paint_ZoomOut, font: Font.regular(17.0), color: .white)
                                )),
                            ], spacing: 2.0)
                        ), insets: UIEdgeInsets(top: 0.0, left: 10.0, bottom: 0.0, right: 12.0)),
                        action: {
                            dismissEyedropper.invoke(Void())
                            performAction.invoke(.zoomOut)
                        }
                    ))
                }
            }
            if let sizeValue {
                state.lastSize = sizeValue
            }
            if state.drawingViewState.isDrawing {
                sizeSliderVisible = false
            }
            
            let textSize = textSize.update(
                component: TextSizeSliderComponent(
                    value: sizeValue ?? state.lastSize,
                    tag: sizeSliderTag,
                    updated: { [weak state] size in
                        if let state = state {
                            dismissEyedropper.invoke(Void())
                            state.updateBrushSize(size)
                            if state.selectedEntity == nil {
                                previewBrushSize.invoke(size)
                            }
                        }
                    }, released: {
                        previewBrushSize.invoke(nil)
                    }
                ),
                availableSize: CGSize(width: 30.0, height: 240.0),
                transition: context.transition
            )
            context.add(textSize
                .position(CGPoint(x: textSize.size.width / 2.0, y: topInset + (context.availableSize.height - topInset - bottomInset) / 2.0))
                .opacity(sizeSliderVisible && controlsAreVisible ? 1.0 : 0.0)
            )

            if component.externalControls {
                component.externalStateUpdated(state.currentMode, drawingScreenExternalControlsAreVisible(isDrawing: state.drawingViewState.isDrawing, isInteractingWithEntities: component.isInteractingWithEntities, isEditingText: isEditingText))
            }

            var leftItems: [GlassControlGroupComponent.Item] = []
            var rightItems: [GlassControlGroupComponent.Item] = []

            if !isEditingText && controlsAreVisible {
                leftItems.append(GlassControlGroupComponent.Item(
                    id: "undo",
                    content: .customIcon(id: "undo", component: AnyComponent(Image(image: state.image(.undo), tintColor: state.drawingViewState.canUndo ? .white : .white.withAlphaComponent(0.4), size: CGSize(width: 30.0, height: 30.0))), insets: .zero),
                    action: state.drawingViewState.canUndo ? {
                        dismissEyedropper.invoke(Void())
                        performAction.invoke(.undo)
                    } : nil
                ))

                if state.drawingViewState.canRedo {
                    leftItems.append(GlassControlGroupComponent.Item(
                        id: "redo",
                        content: .customIcon(id: "redo", component: AnyComponent(Image(image: state.image(.undo), tintColor: state.drawingViewState.canRedo ? .white : .white.withAlphaComponent(0.4), size: CGSize(width: 30.0, height: 30.0), flipHorizontally: true)), insets: .zero),
                        action: state.drawingViewState.canRedo ? {
                            dismissEyedropper.invoke(Void())
                            performAction.invoke(.redo)
                        } : nil
                    ))
                }
            }

            let undoButton = undoButton.update(
                component: GlassBarButtonComponent(
                    size: CGSize(width: 44.0, height: 44.0),
                    backgroundColor: nil,
                    isDark: true,
                    state: .glass,
                    component: AnyComponentWithIdentity(
                        id: "icon",
                        component: AnyComponent(Image(image: state.image(.undo)))
                    ),
                    action: { _ in
                        dismissEyedropper.invoke(Void())
                        performAction.invoke(.undo)
                    },
                    tag: undoButtonTag
                ),
                availableSize: CGSize(width: 44.0, height: 44.0),
                transition: context.transition
            )
            context.add(undoButton
                .position(CGPoint(x: environment.safeInsets.left + undoButton.size.width / 2.0 + 16.0, y: topInset))
                .scale(isEditingText ? 0.01 : 1.0)
                .opacity(0.0)
                //.opacity(isEditingText || !controlsAreVisible ? 0.0 : 1.0)
            )
            
            let redoButton = redoButton.update(
                component: GlassBarButtonComponent(
                    size: CGSize(width: 44.0, height: 44.0),
                    backgroundColor: nil,
                    isDark: true,
                    state: .glass,
                    component: AnyComponentWithIdentity(
                        id: "icon",
                        component: AnyComponent(Image(image: state.image(.undo), flipHorizontally: true))
                    ),
                    action: { _ in
                        dismissEyedropper.invoke(Void())
                        performAction.invoke(.redo)
                    },
                    tag: redoButtonTag
                ),
                availableSize: CGSize(width: 44.0, height: 44.0),
                transition: context.transition
            )
            context.add(redoButton
                .position(CGPoint(x: environment.safeInsets.left + undoButton.size.width + 2.0 + redoButton.size.width / 2.0, y: topInset))
                .scale(state.drawingViewState.canRedo && !isEditingText ? 1.0 : 0.01)
                .opacity(0.0)
                //.opacity(state.drawingViewState.canRedo && !isEditingText && controlsAreVisible ? 1.0 : 0.0)
            )
            
            let clearAllButton = clearAllButton.update(
                component: GlassBarButtonComponent(
                    size: nil,
                    backgroundColor: nil,
                    isDark: true,
                    state: .glass,
                    component: AnyComponentWithIdentity(
                        id: "label",
                        component: AnyComponent(MultilineTextComponent(
                            text: .plain(NSAttributedString(string: strings.Paint_Clear, font: Font.regular(17.0), textColor: .white))
                        ))
                    ),
                    action: { _ in
                        dismissEyedropper.invoke(Void())
                        performAction.invoke(.clear)
                    },
                    tag: clearAllButtonTag
                ),
                availableSize: CGSize(width: 180.0, height: 30.0),
                transition: context.transition
            )
            context.add(clearAllButton
                .position(CGPoint(x: context.availableSize.width - environment.safeInsets.right - clearAllButton.size.width / 2.0 - 13.0, y: topInset))
                .scale(isEditingText ? 0.01 : 1.0)
                .opacity(0.0)
                //.opacity(isEditingText || !controlsAreVisible ? 0.0 : 1.0)
            )
            
            if !isEditingText && controlsAreVisible {
                rightItems.append(GlassControlGroupComponent.Item(
                    id: "clearAll",
                    content: .text(strings.Paint_Clear),
                    action: state.drawingViewState.canClear ? {
                        dismissEyedropper.invoke(Void())
                        performAction.invoke(.clear)
                    } : nil
                ))
            }

            let usesIconTextEditingButtons = drawingScreenUsesIconTextEditingButtons(sourceHint: component.sourceHint)
            if isEditingText {
                leftItems.append(GlassControlGroupComponent.Item(
                    id: "cancel",
                    content: usesIconTextEditingButtons ? .icon("Navigation/Close") : .text(strings.Common_Cancel),
                    action: { [weak state] in
                        if let entity = state?.selectedEntity as? DrawingTextEntity {
                            endEditingTextEntityView.invoke((entity.uuid, true))
                        }
                    }
                ))

                rightItems.append(GlassControlGroupComponent.Item(
                    id: "done",
                    content: usesIconTextEditingButtons ? .icon("Navigation/Done") : .text(strings.Common_Done),
                    action: { [weak state] in
                        if let entity = state?.selectedEntity as? DrawingTextEntity {
                            endEditingTextEntityView.invoke((entity.uuid, false))
                        }
                    }
                ))
            }

            let topButtons = topButtons.update(
                component: GlassControlPanelComponent(
                    theme: defaultDarkPresentationTheme,
                    leftItem: leftItems.isEmpty ? nil : GlassControlPanelComponent.Item(
                        items: leftItems,
                        background: .panel
                    ),
                    centralItem: centerItems.isEmpty ? nil : GlassControlPanelComponent.Item(
                        items: centerItems,
                        background: .panel
                    ),
                    rightItem: rightItems.isEmpty ? nil : GlassControlPanelComponent.Item(
                        items: rightItems,
                        background: usesIconTextEditingButtons && isEditingText ? .color(UIColor(rgb: 0x0088ff)) : .panel
                    ),
                    centerAlignmentIfPossible: true,
                    isDark: true,
                    tag: topButtonsTag
                ),
                availableSize: CGSize(width: context.availableSize.width - 32.0 - controlsStripInset - topTrailingInset, height: 44.0),
                transition: context.transition
            )
            // The panel spans the band beside the strip, so it centres on the band: in a regular-width layout
            // (iPhone Duo's unfolded screen in landscape) `controlsCenterX` is the 430pt column's centre, which put the
            // panel's right end under the strip. Without a strip it stays `controlsCenterX`.
            let topButtonsCenterX: CGFloat = controlsStripInset > 0.0 ? (environment.safeInsets.left + context.availableSize.width - environment.safeInsets.right) / 2.0 : controlsCenterX
            context.add(topButtons
                .position(CGPoint(x: topButtonsCenterX - topTrailingInset * 0.5, y: topInset))
                //.opacity(isEditingText ? 1.0 : 0.0)
            )
                                    
            var color: DrawingColor?
            if let entity = state.selectedEntity, presetColors.contains(entity.color) {
                color = nil
            } else if presetColors.contains(state.currentColor) {
                color = nil
            } else if state.selectedEntity is DrawingStickerEntity {
                color = nil
            } else if [.eraser, .blur].contains(state.drawingState.selectedTool) {
                color = nil
            } else {
                color = state.currentColor
            }
                
            let colorButton = colorButton.update(
                component: ColorSwatchComponent(
                    type: .main,
                    color: color,
                    tag: colorButtonTag,
                    action: { [weak state] in
                        if let state = state {
                            presentColorPicker(state.currentColor)
                        }
                    },
                    holdAction: {
                        if let controller = controller() as? DrawingScreen, let buttonView = controller.node.componentHost.findTaggedView(tag: colorButtonTag) {
                            presentFastColorPicker(buttonView)
                        }
                    },
                    pan: { point in
                        updateFastColorPickerPan(point)
                    },
                    release: {
                        dismissFastColorPicker()
                    }
                ),
                availableSize: CGSize(width: 44.0, height: 44.0),
                transition: context.transition
            )
            context.add(colorButton
                .position(CGPoint(x: leftEdge + colorButton.size.width / 2.0 + 6.0, y: context.availableSize.height - environment.safeInsets.bottom - colorButton.size.height / 2.0 - 89.0 - additionalBottomInset))
                .appear(.default(scale: true))
                .disappear(.default(scale: true))
                .opacity(colorControlsAreVisible ? 1.0 : 0.0)
            )
      
            let modeRightInset: CGFloat = 57.0
            let addButton = addButton.update(
                component: Button(
                    content: AnyComponent(ZStack([
                        AnyComponentWithIdentity(
                            id: "background",
                            component: AnyComponent(
                                BlurredBackgroundComponent(
                                    color:  UIColor(rgb: 0x888888, alpha: 0.3),
                                    cornerRadius: 12.0
                                )
                            )
                        ),
                        AnyComponentWithIdentity(
                            id: "icon",
                            component: AnyComponent(
                                Image(image: state.image(.add))
                            )
                        ),
                    ])),
                    action: { [weak state] in
                        guard let controller = controller() as? DrawingScreen, let state = state else {
                            return
                        }
                        switch state.currentMode {
                        case .drawing:
                            dismissEyedropper.invoke(Void())
                            if let buttonView = controller.node.componentHost.findTaggedView(tag: addButtonTag) as? Button.View {
                                state.presentShapePicker(buttonView)
                            }
                        case .sticker:
                            dismissEyedropper.invoke(Void())
                            state.presentStickerPicker()
                        case .text:
                            dismissEyedropper.invoke(Void())
                            state.addTextEntity()
                        }
                    }
                ).minSize(CGSize(width: 44.0, height: 44.0)).tagged(addButtonTag),
                availableSize: CGSize(width: 24.0, height: 24.0),
                transition: .immediate
            )
            context.add(addButton
                .position(CGPoint(x: rightEdge - addButton.size.width / 2.0 - 6.0, y: context.availableSize.height - environment.safeInsets.bottom - addButton.size.height / 2.0 - 89.0 - additionalBottomInset))
                .appear(.default(scale: true))
                .disappear(.default(scale: true))
                .cornerRadius(12.0)
                .opacity(controlsAreVisible ? 1.0 : 0.0)
            )
            
            if !drawingScreenSkipsBottomControls(sourceHint: component.sourceHint, externalControls: component.externalControls) {
                let doneButton = doneButton.update(
                    component: GlassBarButtonComponent(
                        size: CGSize(width: 44.0, height: 44.0),
                        backgroundColor: UIColor(rgb: 0x0088ff),
                        isDark: true,
                        state: .tintedGlass,
                        component: AnyComponentWithIdentity(
                            id: "icon",
                            component: AnyComponent(
                                BundleIconComponent(name: "Navigation/Done", tintColor: .white)
                            )
                        ),
                        action: { [weak state] _ in
                            dismissEyedropper.invoke(Void())
                            state?.saveToolState()
                            apply.invoke(Void())
                        },
                        tag: doneButtonTag
                    ),
                    availableSize: CGSize(width: 44.0, height: 44.0),
                    transition: .immediate
                )
            
                var doneButtonPosition = CGPoint(x: context.availableSize.width - bottomEdgeInsets.right - doneButton.size.width / 2.0 - 14.0, y: context.availableSize.height - environment.safeInsets.bottom - doneButton.size.height / 2.0 - 2.0 - UIScreenPixel)
                if component.sourceHint == .storyEditor {
                    doneButtonPosition.x = doneButtonPosition.x - 2.0
                    if case .regular = environment.metrics.widthClass {
                        doneButtonPosition.x -= 20.0
                    }
                    doneButtonPosition.y = floorToScreenPixels(context.availableSize.height - previewBottomInset + 3.0 + doneButton.size.height / 2.0) + controlsBottomInset + 5.0
                } else {
                    doneButtonPosition.x = doneButtonPosition.x - 12.0
                    doneButtonPosition.y -= 3.0 - UIScreenPixel
                }
                context.add(doneButton
                    .position(doneButtonPosition)
                    .appear(ComponentTransition.Appear { _, view, transition in
                        transition.animateScale(view: view, from: 0.1, to: 1.0)
                        transition.animateAlpha(view: view, from: 0.0, to: 1.0)
                    
                        transition.animatePosition(view: view, from: CGPoint(x: 12.0, y: 0.0), to: CGPoint(), additive: true)
                    })
                    .disappear(ComponentTransition.Disappear { view, transition, completion in
                        transition.setScale(view: view, scale: 0.1)
                        transition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                            completion()
                        })
                        transition.animatePosition(view: view, from: CGPoint(), to: CGPoint(x: 12.0, y: 0.0), additive: true)
                    })
                    .opacity(controlsAreVisible ? 1.0 : 0.0)
                )
            
                // Between the back and Done buttons, which span iPhone Duo's side strip unless its corner block is at the
                // bottom: then the strip's width comes off too (`bottomControlsStripInset` is 0 otherwise).
                let modeConstrainedWidth: CGFloat
                if component.sourceHint == .storyEditor {
                    modeConstrainedWidth = context.availableSize.width - 66.0 * 2.0 - bottomControlsStripInset
                } else {
                    modeConstrainedWidth = context.availableSize.width - 76.0 * 2.0 - bottomControlsStripInset
                }
                let mode = mode.update(
                    component: ModeComponent(
                        isTablet: false,
                        strings: environment.strings,
                        tintColor: .white,
                        availableModes: [.drawing, .sticker, .text],
                        currentMode: state.currentMode,
                        updatedMode: { [weak state] mode in
                            if let state {
                                dismissEyedropper.invoke(Void())
                                switch mode {
                                case .drawing:
                                    state.updateCurrentMode(.drawing)
                                case .sticker:
                                    state.presentStickerPicker()
                                case .text:
                                    state.addTextEntity()
                                }
                            }
                        },
                        tag: modeTag
                    ),
                    availableSize: CGSize(width: modeConstrainedWidth, height: 44.0),
                    transition: context.transition
                )
                // Centred between the back and Done buttons: on the band beside iPhone Duo's strip where its corner block
                // reaches the bottom (folded landscape-left; on the screen's centre the pill would run under Done, which
                // keeps clear of the block); on the tools column in a regular-width layout. Otherwise the screen's centre.
                let modeCenterX: CGFloat = controlsCenterX
                var modePosition = CGPoint(x: modeCenterX - (modeRightInset - 57.0) / 2.0, y: context.availableSize.height - environment.safeInsets.bottom - mode.size.height / 2.0 - 9.0)
                if component.sourceHint == .storyEditor {
                    modePosition.y = floorToScreenPixels(context.availableSize.height - previewBottomInset + 8.0 + mode.size.height / 2.0) + controlsBottomInset
                } else {
                    modePosition.y += 4.0
                }
                context.add(mode
                    .position(modePosition)
                    .opacity(controlsAreVisible ? 1.0 : 0.0)
                )
            
                let backButton = backButton.update(
                    component: GlassBarButtonComponent(
                        size: CGSize(width: 44.0, height: 44.0),
                        backgroundColor: nil,
                        isDark: true,
                        state: .glass,
                        component: AnyComponentWithIdentity(
                            id: "icon",
                            component: AnyComponent(
                                BundleIconComponent(name: "Navigation/Close", tintColor: .white)
                            )
                        ),
                        action: { [weak state] _ in
                            if let state {
                                dismissEyedropper.invoke(Void())
                                state.saveToolState()
                                dismiss.invoke(Void())
                            }
                        },
                        tag: cancelButtonTag
                    ),
                    availableSize: CGSize(width: 44.0, height: 44.0),
                    transition: .immediate
                )
                var backButtonPosition = CGPoint(x: bottomEdgeInsets.left + backButton.size.width / 2.0 + 14.0, y: context.availableSize.height - environment.safeInsets.bottom - backButton.size.height / 2.0 - 2.0 - UIScreenPixel)
                if component.sourceHint == .storyEditor {
                    backButtonPosition.x = backButtonPosition.x + 2.0
                    if case .regular = environment.metrics.widthClass {
                        backButtonPosition.x += 20.0
                    }
                    backButtonPosition.y = floorToScreenPixels(context.availableSize.height - previewBottomInset + 3.0 + backButton.size.height / 2.0) + controlsBottomInset + 5.0
                } else {
                    backButtonPosition.x = backButtonPosition.x + 12.0
                    backButtonPosition.y -= 3.0 - UIScreenPixel
                }
                context.add(backButton
                    .position(backButtonPosition)
                    .opacity(controlsAreVisible ? 1.0 : 0.0)
                )
            }

            return context.availableSize
        }
    }
}

public class DrawingScreen: ViewController, TGPhotoDrawingInterfaceController, UIDropInteractionDelegate {
    fileprivate final class Node: ViewControllerTracingNode {
        private weak var controller: DrawingScreen?
        private let context: AccountContext
        fileprivate var interaction: DrawingToolsInteraction?
        private let updateState: ActionSlot<DrawingView.NavigationState>
        private let updateColor: ActionSlot<DrawingColor>
        private let performAction: ActionSlot<DrawingView.Action>
        private let updateToolState: ActionSlot<DrawingToolState>
        private let updateSelectedEntity: ActionSlot<DrawingEntity?>
        fileprivate let insertEntity: ActionSlot<DrawingEntity>
        private let deselectEntity: ActionSlot<Void>
        private let updateEntitiesPlayback: ActionSlot<Bool>
        private let previewBrushSize: ActionSlot<CGFloat?>
        private let dismissEyedropper: ActionSlot<Void>
        
        private let requestPresentColorPicker: ActionSlot<Void>
        private let toggleWithEraser: ActionSlot<Void>
        private let toggleWithPreviousTool: ActionSlot<Void>
        fileprivate let insertSticker: ActionSlot<Void>
        fileprivate let insertText: ActionSlot<Void>
        private let updateEntityView: ActionSlot<(UUID, Bool)>
        private let endEditingTextEntityView: ActionSlot<(UUID, Bool)>
        private var isInteractingWithEntities = false
        
        /// Holds the captions' style panel (laid out by the drawing tools interaction) while captions are selected,
        /// on the colour row.
        private let captionsSettingsContainer: UIView = {
            // Transparent contents: a layer that renders nothing gets no real touches (root CLAUDE.md, "iOS 26/27
            // windows and touch delivery"), so a tap between or beside the panel's glyphs would fall through to the
            // canvas and deselect the captions.
            let view = UIView()
            view.layer.contents = generateImage(CGSize(width: 1.0, height: 1.0), opaque: false, rotatedContext: { size, context in
                context.clear(CGRect(origin: .zero, size: size))
            })?.cgImage
            view.isUserInteractionEnabled = false
            view.alpha = 0.0
            return view
        }()
        private var isCaptionsSelected = false
        
        private let apply: ActionSlot<Void>
        private let dismiss: ActionSlot<Void>
        fileprivate let externalAction: ActionSlot<DrawingScreenExternalAction>
        fileprivate weak var externalCancelSourceView: UIView?
        private var lastExternalState: DrawingScreen.ExternalControlsState?
        
        fileprivate let componentHost: ComponentView<ViewControllerComponentContainer.Environment>
                
        private var presentationData: PresentationData
        private let hapticFeedback = HapticFeedback()
        private var validLayout: (ContainerViewLayout, UIInterfaceOrientation?)?
        
        var _drawingView: DrawingView?
        var drawingView: DrawingView {
            if self._drawingView == nil, let controller = self.controller {
                if let externalDrawingView = controller.externalDrawingView {
                    self._drawingView = externalDrawingView
                } else {
                    self._drawingView = DrawingView(size: controller.size)
                }
                self._drawingView?.animationsEnabled = self.context.sharedContext.energyUsageSettings.fullTranslucency
                self._drawingView?.shouldBegin = { [weak self] _ in
                    if let strongSelf = self {
                        if strongSelf._entitiesView?.hasSelection == true {
                            strongSelf._entitiesView?.selectEntity(nil)
                            return false
                        }
                        return true
                    } else {
                        return false
                    }
                }
                self._drawingView?.stateUpdated = { [weak self] state in
                    if let strongSelf = self {
                        strongSelf.updateState.invoke(state)
                    }
                }
                self._drawingView?.cleanupEnabled = !controller.isVideo
                self._drawingView?.getCleanupSourceImage = { [weak self] in
                    guard let self, let controller = self.controller, let currentImage = controller.getCurrentImage()?.cgImage, let drawingView = self._drawingView else {
                        return nil
                    }
                    let size = drawingView.imageSize
                    guard let imageContext = DrawingContext(size: size, scale: 1.0, opaque: true, clear: false) else {
                        return nil
                    }
                    imageContext.withFlippedContext { c in
                        let bounds = CGRect(origin: .zero, size: size)
                        c.draw(currentImage, in: bounds)
                        if let drawingImage = drawingView.drawingImage?.cgImage {
                            c.draw(drawingImage, in: bounds)
                        }
                    }
                    return imageContext.generateImage()
                }
                self._drawingView?.requestedColorPicker = { [weak self] in
                    if let self, let interaction = self.interaction {
                        if let _ = interaction.colorPickerScreen {
                            interaction.dismissColorPicker()
                        } else {
                            self.requestPresentColorPicker.invoke(Void())
                        }
                    }
                }
                self._drawingView?.requestedEraserToggle = { [weak self] in
                    if let self {
                        self.toggleWithEraser.invoke(Void())
                    }
                }
                self._drawingView?.requestedToolsToggle = { [weak self] in
                    if let self {
                        self.toggleWithPreviousTool.invoke(Void())
                    }
                }
                self.performAction.connect { [weak self] action in
                    if let self {
                        if case .clear = action {
                            let sourceView: UIView
                            if let topButtonsView = self.componentHost.findTaggedView(tag: topButtonsTag) as? GlassControlPanelComponent.View, let rightItemView = topButtonsView.rightItemView, rightItemView.itemView(id: AnyHashable("clearAll")) != nil {
                                sourceView = rightItemView.menuSourceView
                            } else {
                                sourceView = self.view
                            }

                            let items: [ContextMenuItem] = [
                                .action(ContextMenuActionItem(text: self.presentationData.strings.Paint_ClearConfirm, textColor: .destructive, icon: { _ in
                                    return nil
                                }, action: { [weak self] f in
                                    f.dismissWithResult(.default)
                                    self?._drawingView?.performAction(.clear)
                                }))
                            ]
                            let presentationData = self.presentationData.withUpdated(theme: defaultDarkPresentationTheme)
                            let contextController = makeContextController(presentationData: presentationData, source: .reference(ReferenceContentSource(sourceView: sourceView, contentArea: mainWindowScreenBounds, customPosition: CGPoint(), actionsPosition: .bottom)), items: .single(ContextController.Items(content: .list(items))))
                            self.controller?.present(contextController, in: .window(.root))
                        } else {
                            self._drawingView?.performAction(action)
                        }
                    }
                }
                self.updateToolState.connect { [weak self] state in
                    if let self {
                        self._drawingView?.updateToolState(state)
                    }
                }
                self.previewBrushSize.connect { [weak self] size in
                    if let self {
                        self._drawingView?.setBrushSizePreview(size)
                    }
                }
                self.dismissEyedropper.connect { [weak self] in
                    if let self {
                        self.interaction?.dismissCurrentEyedropper()
                    }
                }
            }
            return self._drawingView!
        }
        
        var _entitiesView: DrawingEntitiesView?
        var entitiesView: DrawingEntitiesView {
            if self._entitiesView == nil, let controller = self.controller {
                if let externalEntitiesView = controller.externalEntitiesView {
                    self._entitiesView = externalEntitiesView
                } else {
                    self._entitiesView = DrawingEntitiesView(context: self.context, size: controller.size)
                }
                self._drawingView?.entitiesView = self._entitiesView
                self._entitiesView?.drawingView = self._drawingView
                self._entitiesView?.entityAdded = { [weak self] entity in
                    self?._drawingView?.onEntityAdded(entity)
                }
                self._entitiesView?.entityRemoved = { [weak self] entity in
                    self?._drawingView?.onEntityRemoved(entity)
                }
                self._drawingView?.getFullImage = { [weak self] in
                    if let strongSelf = self, let controller = strongSelf.controller, let currentImage = controller.getCurrentImage() {
                        let size = controller.size.fitted(CGSize(width: 256.0, height: 256.0))
                        
                        if let imageContext = DrawingContext(size: size, scale: 1.0, opaque: true, clear: false) {
                            imageContext.withFlippedContext { c in
                                let bounds = CGRect(origin: .zero, size: size)
                                if let cgImage = currentImage.cgImage {
                                    c.draw(cgImage, in: bounds)
                                }
                                if let cgImage = strongSelf.drawingView.drawingImage?.cgImage {
                                    c.draw(cgImage, in: bounds)
                                }
                                telegramFastBlurMore(Int32(imageContext.size.width * imageContext.scale), Int32(imageContext.size.height * imageContext.scale), Int32(imageContext.bytesPerRow), imageContext.bytes)
                                telegramFastBlurMore(Int32(imageContext.size.width * imageContext.scale), Int32(imageContext.size.height * imageContext.scale), Int32(imageContext.bytesPerRow), imageContext.bytes)
                            }
                            return imageContext.generateImage()
                        } else {
                            return nil
                        }
                    } else {
                        return nil
                    }
                }
                self._entitiesView?.selectionContainerView = self.selectionContainerView
                self._entitiesView?.selectionChanged = { [weak self] entity in
                    if let strongSelf = self {
                        strongSelf.updateSelectedEntity.invoke(entity)
                    }
                }
                self.insertEntity.connect { [weak self] entity in
                    if let self, let interaction = self.interaction {
                        interaction.insertEntity(entity)
                    }
                }
                self.deselectEntity.connect { [weak self] in
                    if let strongSelf = self, let entitiesView = strongSelf._entitiesView {
                        entitiesView.selectEntity(nil)
                    }
                }
                self.updateEntitiesPlayback.connect { [weak self] play in
                    if let strongSelf = self, let entitiesView = strongSelf._entitiesView {
                        if play {
                            entitiesView.play()
                        } else {
                            entitiesView.pause()
                        }
                    }
                }
                self.updateEntityView.connect { [weak self] uuid, animated in
                    if let strongSelf = self, let entitiesView = strongSelf._entitiesView {
                        entitiesView.getView(for: uuid)?.update(animated: animated)
                    }
                }
                self.endEditingTextEntityView.connect { [weak self] uuid, reset in
                    if let strongSelf = self, let entitiesView = strongSelf._entitiesView {
                        if let textEntityView = entitiesView.getView(for: uuid) as? DrawingTextEntityView {
                            textEntityView.endEditing(reset: reset)
                        }
                    }
                }
            }
            return self._entitiesView!
        }
        
        private var _selectionContainerView: DrawingSelectionContainerView?
        var selectionContainerView: DrawingSelectionContainerView {
            if self._selectionContainerView == nil, let controller = self.controller {
                if let externalSelectionContainerView = controller.externalSelectionContainerView {
                    self._selectionContainerView = externalSelectionContainerView
                } else {
                    self._selectionContainerView = DrawingSelectionContainerView(frame: .zero)
                }
                
            }
            return self._selectionContainerView!
        }
        
        private var _contentWrapperView: UIView?
        var contentWrapperView: UIView {
            if self._contentWrapperView == nil {
                self._contentWrapperView = UIView()
            }
            return self._contentWrapperView!
        }
        
        init(controller: DrawingScreen) {
            self.controller = controller
            self.context = controller.context
            self.updateState = ActionSlot<DrawingView.NavigationState>()
            self.updateColor = ActionSlot<DrawingColor>()
            self.performAction = ActionSlot<DrawingView.Action>()
            self.updateToolState = ActionSlot<DrawingToolState>()
            self.updateSelectedEntity = ActionSlot<DrawingEntity?>()
            self.insertEntity = ActionSlot<DrawingEntity>()
            self.deselectEntity = ActionSlot<Void>()
            self.updateEntitiesPlayback = ActionSlot<Bool>()
            self.previewBrushSize = ActionSlot<CGFloat?>()
            self.dismissEyedropper = ActionSlot<Void>()
            self.requestPresentColorPicker = ActionSlot<Void>()
            self.toggleWithEraser = ActionSlot<Void>()
            self.toggleWithPreviousTool = ActionSlot<Void>()
            self.insertSticker = ActionSlot<Void>()
            self.insertText = ActionSlot<Void>()
            self.updateEntityView = ActionSlot<(UUID, Bool)>()
            self.endEditingTextEntityView = ActionSlot<(UUID, Bool)>()
            self.apply = ActionSlot<Void>()
            self.dismiss = ActionSlot<Void>()
            self.externalAction = ActionSlot<DrawingScreenExternalAction>()
            
            self.presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            
            self.componentHost = ComponentView<ViewControllerComponentContainer.Environment>()
                        
            super.init()
            
            self.apply.connect { [weak self] _ in
                if let strongSelf = self {
                    strongSelf.controller?.requestApply()
                }
            }
            self.dismiss.connect { [weak self] _ in
                if let strongSelf = self {
                    if strongSelf.drawingView.canUndo || strongSelf.entitiesView.hasChanges {
                        let sourceView = strongSelf.externalCancelSourceView ?? (strongSelf.componentHost.findTaggedView(tag: cancelButtonTag) as? GlassBarButtonComponent.View)?.menuSourceView ?? strongSelf.view
                        let items: [ContextMenuItem] = [
                            .action(ContextMenuActionItem(text: strongSelf.presentationData.strings.PhotoEditor_DiscardChanges, textColor: .destructive, icon: { _ in
                                return nil
                            }, action: { [weak self] f in
                                f.dismissWithResult(.default)
                                self?.controller?.requestDismiss()
                            }))
                        ]
                        let presentationData = strongSelf.presentationData.withUpdated(theme: defaultDarkPresentationTheme)
                        let contextController = makeContextController(presentationData: presentationData, source: .reference(ReferenceContentSource(sourceView: sourceView, contentArea: mainWindowScreenBounds, customPosition: CGPoint())), items: .single(ContextController.Items(content: .list(items))))
                        strongSelf.controller?.present(contextController, in: .window(.root))
                    } else {
                        strongSelf.controller?.requestDismiss()
                    }
                }
            }
        }
        
        override func didLoad() {
            super.didLoad()
            
            self.view.disablesInteractiveKeyboardGestureRecognizer = true
            self.view.disablesInteractiveTransitionGestureRecognizer = true
            defer {
                if self.controller?.externalControls == true {
                    self.interaction?.onTextEditingStarted = { [weak self] in
                        self?.requestTextEditingUpdate()
                    }
                }
            }
            
            guard let controller = self.controller else {
                return
            }
            self.interaction = DrawingToolsInteraction(
                context: self.context,
                drawingView: self.drawingView,
                entitiesView: self.entitiesView,
                contentWrapperView: self.contentWrapperView,
                selectionContainerView: self.selectionContainerView,
                isVideo: controller.isVideo,
                autoselectEntityOnPan: false,
                updateSelectedEntity: { [weak self] entity in
                    if let self {
                        self.updateSelectedEntity.invoke(entity)
                        let isCaptionsSelected = entity is DrawingCaptionsEntity
                        if self.isCaptionsSelected != isCaptionsSelected {
                            self.isCaptionsSelected = isCaptionsSelected
                            self.requestUpdate(transition: .easeInOut(duration: 0.2))
                        }
                    }
                },
                updateVideoPlayback: { [weak controller] isPlaying in
                    if let controller {
                        controller.updateVideoPlayback(isPlaying)
                    }
                },
                updateColor: { [weak self] color in
                    if let self {
                        self.updateColor.invoke(color)
                    }
                },
                onInteractionUpdated: { [weak self] isInteracting in
                    if let self {
                        self.isInteractingWithEntities = isInteracting
                        self.requestUpdate(transition: .easeInOut(duration: 0.2))
                    }
                },
                onTextEditingEnded: { [weak self] _ in
                    guard let self, self.controller?.externalControls == true else {
                        return
                    }
                    self.requestTextEditingUpdate()
                },
                editEntity: { _ in },
                shouldDeleteEntity: { _ in
                    return true
                },
                getCurrentImage: { [weak controller] in
                    return controller?.getCurrentImage()
                },
                getControllerNode: { [weak self] in
                    return self
                },
                present: { [weak self] c, i, a in
                    if let self {
                        self.controller?.present(c, in: i, with: a)
                    }
                },
                addSubview: { [weak self] view in
                    if let self {
                        self.view.addSubview(view)
                    }
                }
            )
            if controller.sourceHint == .chatMediaEditor {
                self.view.addSubview(self.captionsSettingsContainer)
                self.interaction?.captionsSettingsContainer = self.captionsSettingsContainer
                self.interaction?.editCaptions = { [weak controller] entity in
                    controller?.editCaptions?(entity)
                }
            }
        }
        
        func externalStateUpdated(mode: DrawingMode, controlsAreVisible: Bool) {
            let externalState = DrawingScreen.ExternalControlsState(mode: DrawingScreen.Mode(mode), controlsAreVisible: controlsAreVisible)
            if self.lastExternalState == externalState {
                return
            }
            self.lastExternalState = externalState
            DispatchQueue.main.async { [weak self] in
                guard let self, let controller = self.controller, self.lastExternalState == externalState else {
                    return
                }
                controller.externalControlsStateUpdated?(externalState)
            }
        }

        func animateIn() {
            self.entitiesView.selectEntity(nil)
            
            if let view = self.componentHost.findTaggedView(tag: topGradientTag) {
                view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
            }
            if let view = self.componentHost.findTaggedView(tag: bottomGradientTag) {
                view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
            }
            if self.controller?.externalControls == true, let topButtonsView = self.componentHost.findTaggedView(tag: topButtonsTag) as? GlassControlPanelComponent.View {
                topButtonsView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
                ComponentTransition.easeInOut(duration: 0.3).animateBlur(layer: topButtonsView.layer, fromRadius: drawingScreenTopButtonsBlurRadius, toRadius: 0.0)
            } else if let topButtonsView = self.componentHost.findTaggedView(tag: topButtonsTag) as? GlassControlPanelComponent.View {
                topButtonsView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
                
                if let leftItemView = topButtonsView.leftItemView {
                    leftItemView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
                    leftItemView.layer.animateScale(from: 0.01, to: 1.0, duration: 0.3)
                }
                if let rightItemView = topButtonsView.rightItemView {
                    rightItemView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
                    rightItemView.layer.animateScale(from: 0.01, to: 1.0, duration: 0.3)
                }
            }
            if let view = self.componentHost.findTaggedView(tag: modeTag) {
                view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
            }
            if let view = self.componentHost.findTaggedView(tag: addButtonTag) {
                view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
                view.layer.animateScale(from: 0.01, to: 1.0, duration: 0.3)
            }
            var delay: Double = 0.0
            for tag in colorTags {
                if let view = self.componentHost.findTaggedView(tag: tag) {
                    view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3, delay: delay)
                    view.layer.animateScale(from: 0.01, to: 1.0, duration: 0.3, delay: delay)
                    delay += 0.02
                }
            }
            if let view = self.componentHost.findTaggedView(tag: sizeSliderTag) {
                view.layer.animatePosition(from: CGPoint(x: -33.0, y: 0.0), to: CGPoint(), duration: 0.3, additive: true)
            }
            
            if let view = self.componentHost.findTaggedView(tag: cancelButtonTag) {
                view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
                view.layer.animateScale(from: 0.01, to: 1.0, duration: 0.3)
            }
            if let view = self.componentHost.findTaggedView(tag: doneButtonTag) {
                view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
                view.layer.animateScale(from: 0.01, to: 1.0, duration: 0.3)
            }
        }
        
        func animateOut(completion: @escaping () -> Void) {
            if let (layout, orientation) = self.validLayout {
                self.containerLayoutUpdated(layout: layout, orientation: orientation, animateOut: true, transition: .easeInOut(duration: 0.2))
            }
            
            if let view = self.componentHost.findTaggedView(tag: topGradientTag) {
                view.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false)
            }
            if let view = self.componentHost.findTaggedView(tag: bottomGradientTag) {
                if self.controller?.sourceHint == .storyEditor {
                    view.isHidden = true
                }
                view.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false)
            }
            if self.controller?.externalControls == true, let topButtonsView = self.componentHost.findTaggedView(tag: topButtonsTag) as? GlassControlPanelComponent.View {
                topButtonsView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false)
                ComponentTransition.easeInOut(duration: 0.3).animateBlur(layer: topButtonsView.layer, fromRadius: 0.0, toRadius: drawingScreenTopButtonsBlurRadius, removeOnCompletion: false)
            } else if let topButtonsView = self.componentHost.findTaggedView(tag: topButtonsTag) as? GlassControlPanelComponent.View {
                topButtonsView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false)
                
                if let view = topButtonsView.leftItemView {
                    view.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false)
                    view.layer.animateScale(from: 1.0, to: 0.01, duration: 0.3, removeOnCompletion: false)
                }
                if let view = topButtonsView.rightItemView {
                    view.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false)
                    view.layer.animateScale(from: 1.0, to: 0.01, duration: 0.3, removeOnCompletion: false)
                }
            }
            if let view = self.componentHost.findTaggedView(tag: colorButtonTag) as? ColorSwatchComponent.View {
                view.animateOut()
            }
            if let view = self.componentHost.findTaggedView(tag: addButtonTag) {
                view.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false)
                view.layer.animateScale(from: 1.0, to: 0.01, duration: 0.3, removeOnCompletion: false)
            }
            if let view = self.componentHost.findTaggedView(tag: sizeSliderTag) {
                view.layer.animatePosition(from: CGPoint(), to: CGPoint(x: -33.0, y: 0.0), duration: 0.3, removeOnCompletion: false, additive: true)
            }
            
            let keepsColorsOut = self.controller?.externalControls == true
            for tag in colorTags {
                if let view = self.componentHost.findTaggedView(tag: tag) {
                    view.alpha = 0.0
                    view.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: !keepsColorsOut)
                    view.layer.animateScale(from: 1.0, to: 0.01, duration: 0.3, removeOnCompletion: !keepsColorsOut)
                }
            }
            
            if let view = self.componentHost.findTaggedView(tag: toolsTag) as? ToolsComponent.View {
                view.animateOut(completion: {
                    completion()
                })
            } else if let view = self.componentHost.findTaggedView(tag: textSettingsTag) as? TextSettingsComponent.View {
                view.animateOut(completion: {
                    completion()
                })
            }
            
            if let view = self.componentHost.findTaggedView(tag: modeTag) {
                view.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false)
            }
            
            if let view = self.componentHost.findTaggedView(tag: cancelButtonTag) {
                view.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false)
                view.layer.animateScale(from: 1.0, to: 0.01, duration: 0.3, removeOnCompletion: false)
            }
            
            if let view = self.componentHost.findTaggedView(tag: doneButtonTag) {
                view.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false)
                view.layer.animateScale(from: 1.0, to: 0.01, duration: 0.3)
            }
        }
        
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            let result = super.hitTest(point, with: event)
            if result == self.componentHost.view {
                return nil
            }
            return result
        }
        
        func requestTextEditingUpdate() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let (layout, orientation) = self.validLayout else {
                    return
                }
                self.containerLayoutUpdated(layout: layout, orientation: orientation, forceUpdate: true, transition: .easeInOut(duration: 0.2))
            }
        }

        func requestUpdate(transition: ComponentTransition = .immediate) {
            if let (layout, orientation) = self.validLayout {
                self.containerLayoutUpdated(layout: layout, orientation: orientation, transition: transition)
            }
        }
        
        func containerLayoutUpdated(layout: ContainerViewLayout, orientation: UIInterfaceOrientation?, forceUpdate: Bool = false, animateOut: Bool = false, transition: ComponentTransition) {
            guard let controller = self.controller else {
                return
            }
            let isFirstTime = self.validLayout == nil
            self.validLayout = (layout, orientation)
                        
            let environment = ViewControllerComponentContainer.Environment(
                statusBarHeight: layout.navigationBarStatusBarHeight ?? 0.0,
                fullStatusBarHeight: layout.statusBarHeight ?? 0.0,
                navigationHeight: 0.0,
                safeInsets: UIEdgeInsets(
                    top: layout.intrinsicInsets.top + layout.safeInsets.top,
                    left: layout.safeInsets.left,
                    bottom: layout.intrinsicInsets.bottom + layout.safeInsets.bottom,
                    right: layout.safeInsets.right
                ),
                reservedCorners: layout.reservedCorners,
                navigationBarTrailingButtonsInset: layout.navigationBarTrailingButtonsInset,
                additionalInsets: layout.additionalInsets,
                inputHeight: layout.inputHeight ?? 0.0,
                metrics: layout.metrics,
                deviceMetrics: layout.deviceMetrics,
                orientation: orientation,
                isVisible: true,
                theme: self.presentationData.theme,
                strings: self.presentationData.strings,
                dateTimeFormat: self.presentationData.dateTimeFormat,
                controller: { [weak self] in
                    return self?.controller
                }
            )
            
            var transition = transition
            if isFirstTime {
                transition = transition.withUserData(DrawingScreenTransition.animateIn)
            } else if animateOut {
                transition = transition.withUserData(DrawingScreenTransition.animateOut)
            }
            
            let componentSize = self.componentHost.update(
                transition: transition,
                component: AnyComponent(
                    DrawingScreenComponent(
                        context: self.context,
                        sourceHint: controller.sourceHint,
                        externalControls: controller.externalControls,
                        existingStickerPickerInputData: controller.existingStickerPickerInputData,
                        isVideo: controller.isVideo,
                        isAvatar: controller.isAvatar,
                        isInteractingWithEntities: self.isInteractingWithEntities,
                        present: { [weak self] c in
                            self?.controller?.present(c, in: .window(.root))
                        },
                        updateState: self.updateState,
                        updateColor: self.updateColor,
                        performAction: self.performAction,
                        updateToolState: self.updateToolState,
                        updateSelectedEntity: self.updateSelectedEntity,
                        insertEntity: self.insertEntity,
                        deselectEntity: self.deselectEntity,
                        updateEntitiesPlayback: self.updateEntitiesPlayback,
                        previewBrushSize: self.previewBrushSize,
                        dismissEyedropper: self.dismissEyedropper,
                        requestPresentColorPicker: self.requestPresentColorPicker,
                        toggleWithEraser: self.toggleWithEraser,
                        toggleWithPreviousTool: self.toggleWithPreviousTool,
                        insertSticker: self.insertSticker,
                        insertText: self.insertText,
                        updateEntityView: self.updateEntityView,
                        endEditingTextEntityView: self.endEditingTextEntityView,
                        entityViewForEntity: { [weak self] entity in
                            if let self, let entityView = self.entitiesView.getView(for: entity.uuid) {
                                return entityView
                            } else {
                                return nil
                            }
                        },
                        presentGallery: self.controller?.presentGallery,
                        captionsActions: controller.addCaptions.flatMap { addCaptions in
                            return (canAdd: { [weak controller] in
                                return controller?.canAddCaptions?() ?? false
                            }, add: addCaptions)
                        },
                        apply: self.apply,
                        dismiss: self.dismiss,
                        externalAction: self.externalAction,
                        externalStateUpdated: { [weak self] mode, controlsAreVisible in
                            self?.externalStateUpdated(mode: mode, controlsAreVisible: controlsAreVisible)
                        },
                        presentColorPicker: { [weak self] initialColor in
                            self?.interaction?.presentColorPicker(initialColor: initialColor)
                        },
                        presentFastColorPicker: { [weak self] sourceView in
                            self?.interaction?.presentFastColorPicker(sourceView: sourceView)
                        },
                        updateFastColorPickerPan: { [weak self] point in
                            self?.interaction?.updateFastColorPickerPan(point)
                        },
                        dismissFastColorPicker: { [weak self] in
                            self?.interaction?.dismissFastColorPicker()
                        },
                        presentFontPicker: { [weak self] sourceView in
                            self?.interaction?.presentFontPicker(sourceView: sourceView)
                        }
                    )
                ),
                environment: {
                    environment
                },
                forceUpdate: forceUpdate || animateOut,
                containerSize: layout.size
            )
            if let componentView = self.componentHost.view {
                if componentView.superview == nil {
                    self.view.insertSubview(componentView, at: 0)
                    componentView.clipsToBounds = true
                }
                
                let componentFrame = CGRect(origin: .zero, size: componentSize)
                transition.setFrame(view: componentView, frame: CGRect(origin: componentFrame.origin, size: CGSize(width: componentFrame.width, height: componentFrame.height)))
                
                if isFirstTime {
                    self.animateIn()
                    self.updateState.invoke(self.drawingView.internalState)
                }
            }
            
            if self.captionsSettingsContainer.superview != nil {
                // The text settings' row (see `textSettings` in the component): between the colour button's place
                // and the add button.
                let bottomEdgeInsets = environment.bottomEdgeSideInsets()
                var leftEdge: CGFloat = bottomEdgeInsets.left
                var rightEdge: CGFloat = layout.size.width - bottomEdgeInsets.right
                if case .regular = layout.metrics.widthClass {
                    let availableWidth: CGFloat = 430.0
                    leftEdge = floorToScreenPixels((layout.size.width - availableWidth) / 2.0)
                    rightEdge = leftEdge + availableWidth
                }
                let containerFrame = CGRect(x: leftEdge + 12.0, y: layout.size.height - environment.safeInsets.bottom - 44.0 - 89.0 - 8.0, width: max(1.0, rightEdge - 50.0 - leftEdge - 12.0), height: 44.0)
                transition.setFrame(view: self.captionsSettingsContainer, frame: containerFrame)
                let isVisible = self.isCaptionsSelected && !self.isInteractingWithEntities
                self.captionsSettingsContainer.isUserInteractionEnabled = isVisible
                transition.setAlpha(view: self.captionsSettingsContainer, alpha: isVisible ? 1.0 : 0.0)
            }
            
            self.interaction?.containerLayoutUpdated(layout: layout, transition: transition)
        }
    }
    
    fileprivate var node: Node {
        return self.displayNode as! Node
    }
    
    public enum SourceHint {
        case storyEditor
        case chatMediaEditor
    }

    public enum Mode: Equatable {
        case drawing
        case sticker
        case text

        fileprivate init(_ mode: DrawingMode) {
            switch mode {
            case .drawing:
                self = .drawing
            case .sticker:
                self = .sticker
            case .text:
                self = .text
            }
        }

        fileprivate var drawingMode: DrawingMode {
            switch self {
            case .drawing:
                return .drawing
            case .sticker:
                return .sticker
            case .text:
                return .text
            }
        }
    }

    public struct ExternalControlsState: Equatable {
        public let mode: Mode
        public let controlsAreVisible: Bool
    }

    public var externalControlsStateUpdated: ((ExternalControlsState) -> Void)?

    public func setMode(_ mode: Mode) {
        self.node.externalAction.invoke(.mode(mode.drawingMode))
    }

    public func requestExternalApply() {
        self.node.externalAction.invoke(.apply)
    }

    public func requestExternalDismiss(sourceView: UIView?) {
        self.node.externalCancelSourceView = sourceView
        self.node.externalAction.invoke(.dismiss)
    }
    
    private let context: AccountContext
    private let sourceHint: SourceHint?
    fileprivate let externalControls: Bool
    private let size: CGSize
    private let originalSize: CGSize
    private let isVideo: Bool
    private let isAvatar: Bool
    private let externalDrawingView: DrawingView?
    private let externalEntitiesView: DrawingEntitiesView?
    private let externalSelectionContainerView: DrawingSelectionContainerView?
    private let existingStickerPickerInputData: Promise<StickerPickerInput>?
    
    public var requestDismiss: () -> Void = {}
    public var requestApply: () -> Void = {}
    public var getCurrentImage: () -> UIImage? = { return nil }
    public var updateVideoPlayback: (Bool) -> Void = { _ in }
    
    public var presentGallery: (() -> Void)?
    
    /// "Captions" in the sticker picker: offered when `addCaptions` is set and `canAddCaptions` says so. The editor
    /// inserts the captions object itself (`insertEntity`).
    public var canAddCaptions: (() -> Bool)?
    public var addCaptions: (() -> Void)?
    /// Opens the captions' phrase editor; a tap on selected captions calls it.
    public var editCaptions: ((DrawingCaptionsEntity) -> Void)?
    
    public func insertEntity(_ entity: DrawingEntity, position: CGPoint?) {
        self.node.interaction?.insertEntity(entity, scale: nil, position: position)
    }
    
    public func removeEntityIfAllowed(_ entity: DrawingEntity) {
        self.node.interaction?.removeEntityIfAllowed(entity)
    }
    
    public init(context: AccountContext, sourceHint: SourceHint? = nil, externalControls: Bool = false, size: CGSize, originalSize: CGSize, isVideo: Bool, isAvatar: Bool, drawingView: DrawingView?, entitiesView: (UIView & TGPhotoDrawingEntitiesView)?, selectionContainerView: DrawingSelectionContainerView?, existingStickerPickerInputData: Promise<StickerPickerInput>? = nil) {
        self.context = context
        self.sourceHint = sourceHint
        self.externalControls = externalControls
        self.size = size
        self.originalSize = originalSize
        self.isVideo = isVideo
        self.isAvatar = isAvatar
        self.existingStickerPickerInputData = existingStickerPickerInputData
        
        if let drawingView {
            self.externalDrawingView = drawingView
        } else {
            self.externalDrawingView = nil
        }
        
        if let entitiesView = entitiesView as? DrawingEntitiesView {
            self.externalEntitiesView = entitiesView
        } else {
            self.externalEntitiesView = nil
        }
        
        if let selectionContainerView = selectionContainerView {
            self.externalSelectionContainerView = selectionContainerView
        } else {
            self.externalSelectionContainerView = nil
        }
        
        super.init(navigationBarPresentationData: nil)
        
        self.statusBar.statusBarStyle = .Hide
        self.supportedOrientations = ViewControllerSupportedOrientations(regularSize: .all, compactSize: .portrait)
    }
    
    required public init(coder: NSCoder) {
        preconditionFailure()
    }
    
    public var drawingView: DrawingView {
        return self.node.drawingView
    }
    
    public var entitiesView: DrawingEntitiesView {
        return self.node.entitiesView
    }
    
    public var selectionContainerView: DrawingSelectionContainerView {
        return self.node.selectionContainerView
    }
    
    public var contentWrapperView: UIView {
        return self.node.contentWrapperView
    }
    
    override public func loadDisplayNode() {
        self.displayNode = Node(controller: self)

        super.displayNodeDidLoad()
        
        let dropInteraction = UIDropInteraction(delegate: self)
        self.drawingView.addInteraction(dropInteraction)
    }
    
    public func generateDrawingResultData() -> DrawingResultData? {
        if self.drawingView.isEmpty && self.entitiesView.entities.isEmpty {
            return nil
        }
        
        let drawingImage = self.drawingView.drawingImage
        
        let _ = self.entitiesView.entitiesData
        let codableEntities = self.entitiesView.entities.filter { !($0 is DrawingMediaEntity) }.compactMap({ CodableDrawingEntity(entity: $0) })
        return DrawingResultData(data: self.drawingView.drawingData, drawingImage: drawingImage, entities: codableEntities)
    }
    
    public func generateResultData() -> TGPaintingData? {
        if self.drawingView.isEmpty && self.entitiesView.entities.isEmpty {
            return nil
        }
        
        let paintingImage = generateImage(self.drawingView.imageSize, contextGenerator: { size, context in
            let bounds = CGRect(origin: .zero, size: size)
            context.clear(bounds)
            if let cgImage = self.drawingView.drawingImage?.cgImage {
                context.draw(cgImage, in: bounds)
            }
        }, opaque: false, scale: 1.0)
        
        var hasAnimatedEntities = false
    
        for entity in self.entitiesView.entities {
            if entity.isAnimated {
                hasAnimatedEntities = true
                break
            }
        }
            
        let finalImage = generateImage(self.drawingView.imageSize, contextGenerator: { size, context in
            let bounds = CGRect(origin: .zero, size: size)
            context.clear(bounds)
            if let cgImage = paintingImage?.cgImage {
                context.draw(cgImage, in: bounds)
            }
            context.translateBy(x: size.width / 2.0, y: size.height / 2.0)
            context.scaleBy(x: 1.0, y: -1.0)
            context.translateBy(x: -size.width / 2.0, y: -size.height / 2.0)
            
            //hide animated
            self.entitiesView.layer.render(in: context)
        }, opaque: false, scale: 1.0)
        
        if #available(iOS 16.0, *) {
            let path = NSTemporaryDirectory() + "img.jpg"
            try? finalImage?.jpegData(compressionQuality: 0.9)?.write(to: URL(filePath: path))
        }
        
        var image = paintingImage
        var stillImage: UIImage?
        if hasAnimatedEntities {
            stillImage = finalImage
        } else {
            image = finalImage
        }
        
        let drawingData = self.drawingView.drawingData
        let entitiesData = self.entitiesView.entitiesData
        
        var stickers: [Any] = []
        for entity in self.entitiesView.entities {
            if let sticker = entity as? DrawingStickerEntity, case let .file(file, _) = sticker.content {
                let coder = EnginePostboxEncoder()
                coder.encodeRootObject(file.media)
                stickers.append(coder.makeData())
            } else if let text = entity as? DrawingTextEntity, let subEntities = text.renderSubEntities {
                for sticker in subEntities {
                    if let sticker = sticker as? DrawingStickerEntity, case let .file(file, _) = sticker.content {
                        let coder = EnginePostboxEncoder()
                        coder.encodeRootObject(file.media)
                        stickers.append(coder.makeData())
                    }
                }
            }
        }
        
        return TGPaintingData(drawing: drawingData, entitiesData: entitiesData, image: image, stillImage: stillImage, hasAnimation: hasAnimatedEntities, stickers: stickers)
    }
        
    public func animateOut(_ completion: @escaping (() -> Void)) {
        self.entitiesView.selectEntity(nil)
        
        self.node.animateOut(completion: {
            completion()
        })
    }
            
    private var orientation: UIInterfaceOrientation?
    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)

        (self.displayNode as! Node).containerLayoutUpdated(layout: layout, orientation: self.orientation, transition: ComponentTransition(transition))
    }
    
    public func adapterContainerLayoutUpdatedSize(_ size: CGSize, intrinsicInsets: UIEdgeInsets, safeInsets: UIEdgeInsets, statusBarHeight: CGFloat, inputHeight: CGFloat, orientation: UIInterfaceOrientation, isRegular: Bool, animated: Bool) {
        let reservedCorners = reservedCornersForHostedLayout(size: size, orientation: orientation)
        var statusBarHeight = statusBarHeight
        if let island = reservedCorners.topRight, safeInsets.left.isZero, safeInsets.right.isZero {
            // iPhone Duo unfolded portrait: the host reports the system's 2pt status sliver beside the status island,
            // while the window takes the island's height as the status height. Taking it here too puts the top row on
            // the island's clock line, as when the screen is presented directly.
            statusBarHeight = max(statusBarHeight, island.height)
        }
        var intrinsicInsets = intrinsicInsets
        if intrinsicInsets.top.isZero {
            intrinsicInsets.top = statusBarHeight
        }
        let layout = ContainerViewLayout(
            size: size,
            metrics: LayoutMetrics(widthClass: isRegular ? .regular : .compact, heightClass: isRegular ? .regular : .compact, orientation: nil),
            deviceMetrics: DeviceMetrics(screenSize: size, scale: UIScreen.main.scale, statusBarHeight: statusBarHeight, onScreenNavigationHeight: nil),
            intrinsicInsets: intrinsicInsets,
            safeInsets: safeInsets,
            // The host's screen corners (iPhone Duo's status corner or island; `.none` elsewhere), so the screen keeps its
            // top row beside the island as it does when presented directly.
            reservedCorners: reservedCorners,
            division: nil,
            additionalInsets: .zero,
            statusBarHeight: statusBarHeight,
            inputHeight: inputHeight,
            inputHeightIsInteractivellyChanging: false,
            inVoiceOver: false,
            presentedInFormSheet: false
        )
        self.orientation = orientation
        self.containerLayoutUpdated(layout, transition: animated ? .animated(duration: 0.3, curve: .easeInOut) : .immediate)
    }
    
    @available(iOSApplicationExtension 11.0, iOS 11.0, *)
    public func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        return session.hasItemsConforming(toTypeIdentifiers: [UTType.image.identifier])
    }
    
    @available(iOSApplicationExtension 11.0, iOS 11.0, *)
    public func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        let operation: UIDropOperation
        operation = .copy
        return UIDropProposal(operation: operation)
    }
    
    @available(iOSApplicationExtension 11.0, iOS 11.0, *)
    public func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        session.loadObjects(ofClass: UIImage.self) { [weak self] imageItems in
            guard let strongSelf = self else {
                return
            }
            let images = imageItems as! [UIImage]
            if images.count == 1, let image = images.first, max(image.size.width, image.size.height) > 1.0 {
                // Upright pixels for the export, which reads `cgImage` (bugs.telegram.org c/67904).
                let entity = DrawingStickerEntity(content: .image(image.fixedOrientation(), .sticker))
                strongSelf.node.insertEntity.invoke(entity)
            }
        }
    }
    
    @available(iOSApplicationExtension 11.0, iOS 11.0, *)
    public func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: UIDropSession) {
    }
    
    @available(iOSApplicationExtension 11.0, iOS 11.0, *)
    public func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: UIDropSession) {
    }
}

public final class DrawingToolsInteraction {
    private let context: AccountContext
    private let drawingView: DrawingView
    private let entitiesView: DrawingEntitiesView
    private weak var contentWrapperView: UIView?
    private let selectionContainerView: DrawingSelectionContainerView
    private let isVideo: Bool
    private let autoSelectEntityOnPan: Bool
    private let updateSelectedEntity: (DrawingEntity?) -> Void
    private let updateVideoPlayback: (Bool) -> Void
    private let updateColor: (DrawingColor) -> Void
    
    private let onInteractionUpdated: (Bool) -> Void
    private let onTextEditingEnded: (Bool) -> Void
    public var onTextEditingStarted: (() -> Void)?
    private let editEntity: (DrawingEntity) -> Void
    private let shouldDeleteEntity: (DrawingEntity) -> Bool
    
    public let getCurrentImage: () -> UIImage?
    private let getControllerNode: () -> ASDisplayNode?
    private let present: (ViewController, PresentationContextType, Any?) -> Void
    private let addSubview: (UIView) -> Void
    
    private let textEditAccessoryView: UIInputView
    private let textEditAccessoryHost: ComponentView<Empty>
    
    /// Where the captions' style panel goes while a captions object is selected; supplied by the editor.
    public var captionsSettingsContainer: UIView?
    private let captionsSettingsHost = ComponentView<Empty>()
    /// Opens the captions' word correction; a tap on selected captions calls it.
    public var editCaptions: ((DrawingCaptionsEntity) -> Void)?
    
    private var currentEyedropperView: EyedropperView?
    private weak var currentMenuController: ContextMenuController?
    
    private let hapticFeedback = HapticFeedback()
    
    private var isActive = false
    private var validLayout: ContainerViewLayout?
    
    public init(
        context: AccountContext,
        drawingView: DrawingView,
        entitiesView: DrawingEntitiesView,
        contentWrapperView: UIView,
        selectionContainerView: DrawingSelectionContainerView,
        isVideo: Bool,
        autoselectEntityOnPan: Bool,
        updateSelectedEntity: @escaping (DrawingEntity?) -> Void,
        updateVideoPlayback: @escaping (Bool) -> Void,
        updateColor: @escaping (DrawingColor) -> Void,
        onInteractionUpdated: @escaping (Bool) -> Void,
        onTextEditingEnded: @escaping (Bool) -> Void,
        editEntity: @escaping (DrawingEntity) -> Void,
        shouldDeleteEntity: @escaping (DrawingEntity) -> Bool,
        getCurrentImage: @escaping () -> UIImage?,
        getControllerNode: @escaping () -> ASDisplayNode?,
        present: @escaping (ViewController, PresentationContextType, Any?) -> Void,
        addSubview: @escaping (UIView) -> Void
    ) {
        self.context = context
        self.drawingView = drawingView
        self.entitiesView = entitiesView
        self.contentWrapperView = contentWrapperView
        self.selectionContainerView = selectionContainerView
        self.isVideo = isVideo
        self.autoSelectEntityOnPan = autoselectEntityOnPan
        self.updateSelectedEntity = updateSelectedEntity
        self.updateVideoPlayback = updateVideoPlayback
        self.updateColor = updateColor
        self.onInteractionUpdated = onInteractionUpdated
        self.onTextEditingEnded = onTextEditingEnded
        self.editEntity = editEntity
        self.shouldDeleteEntity = shouldDeleteEntity
        self.getCurrentImage = getCurrentImage
        self.getControllerNode = getControllerNode
        self.present = present
        self.addSubview = addSubview
        
        self.textEditAccessoryView = UIInputView(frame: CGRect(origin: .zero, size: CGSize(width: 100.0, height: 44.0)), inputViewStyle: .keyboard)
        self.textEditAccessoryHost = ComponentView<Empty>()
        
        self.activate()
    }
    
    public func reset() {
        self.drawingView.stateUpdated = { _ in }
    }
    
    public func activate() {
        self.isActive = true
        
        self.entitiesView.autoSelectEntities = self.autoSelectEntityOnPan
        self.entitiesView.selectionContainerView = self.selectionContainerView
        self.entitiesView.selectionChanged = { [weak self] entity in
            if let self {
                if let entity = entity as? DrawingCaptionsEntity, let captionsView = self.entitiesView.getView(for: entity.uuid) as? DrawingCaptionsEntityView {
                    captionsView.requestEdit = { [weak self, weak entity] in
                        if let self, let entity {
                            self.editCaptions?(entity)
                        }
                    }
                }
                self.updateSelectedEntity(entity)
            }
        }
        self.entitiesView.onInteractionUpdated = { [weak self] isInteracting in
            if let self {
                self.onInteractionUpdated(isInteracting)
            }
        }
        self.entitiesView.onTextEditingEnded = { [weak self] reset in
            if let self {
                self.onTextEditingEnded(reset)
            }
        }
        self.entitiesView.requestedMenuForEntityView = { [weak self] entityView, isTopmost in
            guard let self, let node = self.getControllerNode() else {
                return
            }
            if self.currentMenuController != nil {
                if let entityView = entityView as? DrawingTextEntityView {
                    entityView.beginEditing(accessoryView: self.textEditAccessoryView)
                    self.onTextEditingStarted?()
                }
                return
            }
            
            var isVideo = false
            var isAdditional = false
            var isMessage = false
            var isLink = false
            var isWeather = false
            let isCaptions = entityView.entity is DrawingCaptionsEntity
            if let entity = entityView.entity as? DrawingStickerEntity {
                if case let .dualVideoReference(isAdditionalValue) = entity.content {
                    isVideo = true
                    isAdditional = isAdditionalValue
                } else if case .message = entity.content {
                    isMessage = true
                } else if case .gift = entity.content {
                    isMessage = true
                }
            } else if entityView.entity is DrawingLinkEntity {
                isLink = true
            } else if entityView.entity is DrawingWeatherEntity {
                isWeather = true
            }
            
            guard (!isVideo || isAdditional) && (!isMessage || !isTopmost) else {
                return
            }
            
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }.withUpdated(theme: defaultDarkPresentationTheme)
            var actions: [ContextMenuAction] = []
            if !isMessage {
                actions.append(ContextMenuAction(content: .text(title: presentationData.strings.Paint_Delete, accessibilityLabel: presentationData.strings.Paint_Delete), action: { [weak self, weak entityView] in
                    if let self, let entityView {
                        if self.shouldDeleteEntity(entityView.entity) {
                            self.entitiesView.remove(uuid: entityView.entity.uuid, animated: true)
                        }
                    }
                }))
            }
            if entityView is DrawingLocationEntityView || entityView is DrawingLinkEntityView {
                actions.append(ContextMenuAction(content: .text(title: presentationData.strings.Paint_Edit, accessibilityLabel: presentationData.strings.Paint_Edit), action: { [weak self, weak entityView] in
                    if let self, let entityView {
                        self.editEntity(entityView.entity)
                        self.entitiesView.selectEntity(entityView.entity)
                    }
                }))
            } else if let entityView = entityView as? DrawingCaptionsEntityView {
                // No Edit while the transcription runs (`isPending`): there are no words to edit yet.
                if !entityView.captionsEntity.isPending {
                    actions.append(ContextMenuAction(content: .text(title: presentationData.strings.Paint_Edit, accessibilityLabel: presentationData.strings.Paint_Edit), action: { [weak self, weak entityView] in
                        if let self, let entityView, let entity = entityView.entity as? DrawingCaptionsEntity {
                            self.editCaptions?(entity)
                        }
                    }))
                }
            } else if let entityView = entityView as? DrawingTextEntityView {
                actions.append(ContextMenuAction(content: .text(title: presentationData.strings.Paint_Edit, accessibilityLabel: presentationData.strings.Paint_Edit), action: { [weak self, weak entityView] in
                    if let self, let entityView {
                        entityView.beginEditing(accessoryView: self.textEditAccessoryView)
                        self.onTextEditingStarted?()
                        self.entitiesView.selectEntity(entityView.entity)
                    }
                }))
            } else if (entityView is DrawingStickerEntityView || entityView is DrawingBubbleEntityView) && !isVideo && !isMessage {
                actions.append(ContextMenuAction(content: .text(title: presentationData.strings.Paint_Flip, accessibilityLabel: presentationData.strings.Paint_Flip), action: { [weak self] in
                    if let self {
                        self.flipSelectedEntity()
                    }
                }))
            }
            if !isTopmost && !isVideo {
                actions.append(ContextMenuAction(content: .text(title: presentationData.strings.Paint_MoveForward, accessibilityLabel: presentationData.strings.Paint_MoveForward), action: { [weak self, weak entityView] in
                    if let self, let entityView {
                        self.entitiesView.bringToFront(uuid: entityView.entity.uuid)
                    }
                }))
            }
            if !isVideo && !isMessage && !isLink && !isWeather && !isCaptions {
                if let stickerEntity = entityView.entity as? DrawingStickerEntity, case let .file(_, type) = stickerEntity.content, case .reaction = type {
                    
                } else {
                    actions.append(ContextMenuAction(content: .text(title: presentationData.strings.Paint_Duplicate, accessibilityLabel: presentationData.strings.Paint_Duplicate), action: { [weak self, weak entityView] in
                        if let self, let entityView {
                            self.duplicateEntity(entityView.entity)
                        }
                    }))
                }
            }
            
            
            if #available(iOS 17.0, *), let stickerEntity = entityView.entity as? DrawingStickerEntity, stickerEntity.canCutOut {
                actions.append(ContextMenuAction(content: .text(title: presentationData.strings.Paint_CutOut, accessibilityLabel: presentationData.strings.Paint_CutOut), action: { [weak self, weak entityView] in
                    if let self, let entityView, let entity = entityView.entity as? DrawingStickerEntity, case let .image(image, _) = entity.content {
                        let _ = (cutoutStickerImage(from: image)
                        |> deliverOnMainQueue).start(next: { [weak entity] result in
                            if let result, let entity {
                                let newEntity = DrawingStickerEntity(content: .image(result, .sticker))
                                newEntity.referenceDrawingSize = entity.referenceDrawingSize
                                newEntity.scale = entity.scale
                                newEntity.position = entity.position
                                newEntity.rotation = entity.rotation
                                newEntity.mirrored = entity.mirrored
                                let newEntityView = self.entitiesView.add(newEntity)
                                
                                entityView.selectionView?.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2)
                                if let newEntityView = newEntityView as? DrawingStickerEntityView {
                                    newEntityView.playCutoutAnimation()
                                }
                                self.entitiesView.selectEntity(newEntity, animate: false)
                                newEntityView.selectionView?.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                                
                                if let entityView = entityView as? DrawingStickerEntityView {
                                    entityView.playDissolveAnimation()
                                    self.entitiesView.remove(uuid: entity.uuid, animated: false)
                                }
                            }
                        })
                    }
                }))
            }
            
            let entityFrame = entityView.convert(entityView.selectionBounds, to: node.view).offsetBy(dx: 0.0, dy: -6.0)
            let controller = makeContextMenuController(actions: actions)
            let bounds = node.bounds.insetBy(dx: 0.0, dy: 160.0)
            self.present(
                controller,
                .window(.root),
                ContextMenuControllerPresentationArguments(sourceNodeAndRect: { [weak node] in
                    if let node {
                        return (node, entityFrame, node, bounds)
                    } else {
                        return nil
                    }
                })
            )
            self.currentMenuController = controller
        }
    }
        
    public func deactivate() {
        self.isActive = false
    }
    
    public func insertEntity(_ entity: DrawingEntity, scale: CGFloat? = nil, position: CGPoint? = nil, select: Bool = true) {
        self.entitiesView.prepareNewEntity(entity, scale: scale, position: position)
        self.entitiesView.add(entity)
        if select {
            self.entitiesView.selectEntity(entity, animate: !(entity is DrawingTextEntity))
        }
        
        if let entityView = self.entitiesView.getView(for: entity.uuid) {
            if let textEntityView = entityView as? DrawingTextEntityView {
                textEntityView.beginEditing(accessoryView: self.textEditAccessoryView)
                self.onTextEditingStarted?()
                
                textEntityView.replaceWithImage = { [weak self] image, isSticker in
                    if let self {
                        self.insertEntity(DrawingStickerEntity(content: .image(image, isSticker ? .sticker : .rectangle)), scale: 2.5)
                    }
                }
                textEntityView.replaceWithAnimatedImage = { [weak self] data, thumbnailImage in
                    if let self {
                        self.insertEntity(DrawingStickerEntity(content: .animatedImage(data, thumbnailImage)), scale: 2.5)
                    }
                }
            } else {
                if self.isVideo {
                    self.seekNewEntityView(entityView)
                    entityView.play()
                }
                
                entityView.animateInsertion()
            }
        }
    }
    
    /// A new object starts at time 0, except captions: they show the phrase at the editor's playback time from the
    /// first frame, not the phrase at 0 until the first tick.
    private func seekNewEntityView(_ entityView: DrawingEntityView) {
        if let captionsView = entityView as? DrawingCaptionsEntityView {
            captionsView.seek(to: captionsView.currentPlaybackTime?() ?? 0.0)
        } else {
            entityView.seek(to: 0.0)
        }
    }
    
    /// Removes the entity through the same gate as the context menu's Delete.
    public func removeEntityIfAllowed(_ entity: DrawingEntity, animated: Bool = true) {
        if self.shouldDeleteEntity(entity) {
            self.entitiesView.remove(uuid: entity.uuid, animated: animated)
        }
    }
    
    public func duplicateEntity(_ entity: DrawingEntity) {
        let newEntity = self.entitiesView.duplicate(entity)
        self.entitiesView.selectEntity(newEntity)
        
        if let entityView = self.entitiesView.getView(for: newEntity.uuid) {
            if self.isVideo {
                self.seekNewEntityView(entityView)
                entityView.play()
            }
            
            entityView.animateInsertion()
        }
    }
    
    public func endTextEditing(reset: Bool) {
        if let entityView = self.entitiesView.selectedEntityView as? DrawingTextEntityView {
            entityView.endEditing(reset: reset)
        }
    }
    
    public func updateEntitySize(_ size: CGFloat) {
        if let selectedEntityView = self.entitiesView.selectedEntityView {
            if let textEntity = selectedEntityView.entity as? DrawingTextEntity {
                textEntity.fontSize = size
            } else if let captionsEntity = selectedEntityView.entity as? DrawingCaptionsEntity, let captionsView = selectedEntityView as? DrawingCaptionsEntityView {
                captionsEntity.payload.fontSize = size
                captionsView.updateContent()
                return
            } else {
                selectedEntityView.entity.lineWidth = size
            }
            selectedEntityView.update()
        }
    }
    
    public func flipSelectedEntity() {
        if let selectedEntityView = self.entitiesView.selectedEntityView {
            let selectedEntity = selectedEntityView.entity
            if let entity = selectedEntity as? DrawingBubbleEntity {
                var updatedTailPosition = entity.tailPosition
                updatedTailPosition.x = 1.0 - updatedTailPosition.x
                entity.tailPosition = updatedTailPosition
                selectedEntityView.update(animated: false)
            } else if let entity = selectedEntity as? DrawingStickerEntity {
                entity.mirrored = !entity.mirrored
                selectedEntityView.update(animated: true)
            }
        }
    }
    
    func presentEyedropper(retryLaterForVideo: Bool = true, dismissed: @escaping () -> Void) {
        guard var contentWrapperView = self.contentWrapperView, let controllerView = self.getControllerNode()?.view else {
            return
        }

        if contentWrapperView.frame.width.isZero {
            guard let fallbackContentWrapperView = self.entitiesView.superview else {
                return
            }
            contentWrapperView = fallbackContentWrapperView
        }

        var visibleFrame = contentWrapperView.convert(contentWrapperView.bounds, to: controllerView).intersection(controllerView.bounds)
        var ancestorView = contentWrapperView.superview
        while let view = ancestorView {
            if view.clipsToBounds {
                visibleFrame = visibleFrame.intersection(view.convert(view.bounds, to: controllerView))
            }
            ancestorView = view.superview
        }
        guard !visibleFrame.isEmpty else {
            return
        }

        self.entitiesView.pause()
        
        if self.isVideo && retryLaterForVideo {
            self.updateVideoPlayback(false)
            Queue.mainQueue().after(0.1) {
                self.presentEyedropper(retryLaterForVideo: false, dismissed: dismissed)
            }
            return
        }

        let currentImage = self.getCurrentImage()
        
        let sourceImage = generateImage(self.drawingView.imageSize, contextGenerator: { size, context in
            let bounds = CGRect(origin: .zero, size: size)
            if let cgImage = currentImage?.cgImage {
                context.draw(cgImage, in: bounds)
            }
            if self.drawingView.superview !== self.entitiesView {
                if let cgImage = self.drawingView.drawingImage?.cgImage {
                    context.draw(cgImage, in: bounds)
                }
            }
            context.translateBy(x: size.width / 2.0, y: size.height / 2.0)
            context.scaleBy(x: 1.0, y: -1.0)
            context.translateBy(x: -size.width / 2.0, y: -size.height / 2.0)
            self.entitiesView.layer.render(in: context)
        }, opaque: true, scale: 1.0)
        
        guard let sourceImage else {
            return
        }
        
        let eyedropperView = EyedropperView(containerSize: visibleFrame.size, drawingView: self.drawingView, sourceImage: sourceImage)
        eyedropperView.completed = { [weak self] color in
            if let self {
                self.updateColor(color)
                self.entitiesView.play()
                self.updateVideoPlayback(true)

                dismissed()
            }
        }
        eyedropperView.dismissed = { [weak self] in
            if let self {
                self.entitiesView.play()
                self.updateVideoPlayback(true)
            }
        }
        eyedropperView.frame = visibleFrame
        self.addSubview(eyedropperView)
        self.currentEyedropperView = eyedropperView
    }
    
    func dismissCurrentEyedropper() {
        if let currentEyedropperView = self.currentEyedropperView {
            self.currentEyedropperView = nil
            currentEyedropperView.dismiss()
        }
    }
    
    weak var colorPickerScreen: ColorPickerScreen?
    func presentColorPicker(initialColor: DrawingColor, dismissed: @escaping () -> Void = {}) {
        self.dismissCurrentEyedropper()
        self.dismissFontPicker()
        
        self.hapticFeedback.impact(.medium)
        var didDismiss = false
        let colorController = ColorPickerScreen(context: self.context, initialColor: initialColor, updated: { [weak self] color in
            if let self {
                self.updateColor(color)
            }
        }, openEyedropper: { [weak self] in
            if let self {
                self.presentEyedropper(dismissed: dismissed)
            }
        }, dismissed: {
            if !didDismiss {
                didDismiss = true
                dismissed()
            }
        })
        self.present(colorController, .window(.root), nil)
        self.colorPickerScreen = colorController
    }
    
    func dismissColorPicker() {
        if let colorPickerScreen = self.colorPickerScreen {
            self.colorPickerScreen = nil
            colorPickerScreen.dismiss()
        }
    }
    
    private var fastColorPickerView: ColorSpectrumPickerView?
    func presentFastColorPicker(sourceView: UIView) {
        self.dismissCurrentEyedropper()
        self.dismissFontPicker()
        
        guard self.fastColorPickerView == nil, let superview = sourceView.superview else {
            return
        }
        
        self.hapticFeedback.impact(.medium)
        
        let size = CGSize(width: min(350.0, superview.frame.width - 8.0 - 24.0), height: 296.0)
        
        let fastColorPickerView = ColorSpectrumPickerView(frame: CGRect(origin: CGPoint(x: sourceView.frame.minX + 5.0, y: sourceView.frame.maxY - size.height - 6.0), size: size))
        fastColorPickerView.selected = { [weak self] color in
            if let self {
                self.updateColor(color)
            }
        }
        let _ = fastColorPickerView.updateLayout(size: size, selectedColor: nil)
        sourceView.superview?.addSubview(fastColorPickerView)
        
        fastColorPickerView.animateIn()
        
        self.fastColorPickerView = fastColorPickerView
    }
    
    func updateFastColorPickerPan(_ point: CGPoint) {
        guard let fastColorPickerView = self.fastColorPickerView else {
            return
        }
        fastColorPickerView.handlePan(point: point)
    }
    
    func dismissFastColorPicker() {
        guard let fastColorPickerView = self.fastColorPickerView else {
            return
        }
        self.fastColorPickerView = nil
        fastColorPickerView.animateOut(completion: { [weak fastColorPickerView] in
            fastColorPickerView?.removeFromSuperview()
        })
    }
    
    private static let pickerFonts: [DrawingTextFont] = [
        .sanFrancisco,
        .other("AmericanTypewriter", "Typewriter"),
        .other("AvenirNext-DemiBoldItalic", "Avenir Next"),
        .other("CourierNewPS-BoldMT", "Courier New"),
        .other("Noteworthy-Bold", "Noteworthy"),
        .other("Georgia-Bold", "Georgia"),
        .other("Papyrus", "Papyrus"),
        .other("SnellRoundhand-Bold", "Snell Roundhand")
    ]
    
    private weak var currentFontPicker: ContextController?
    func presentFontPicker(sourceView: UIView) {
        guard !self.dismissFontPicker(), let validLayout = self.validLayout else {
            return
        }
        
        if let entityView = self.entitiesView.selectedEntityView as? DrawingTextEntityView {
            entityView.textChanged = { [weak self] in
                self?.dismissFontPicker()
            }
        }
        
        let fonts = DrawingToolsInteraction.pickerFonts
        
        var items: [ContextMenuItem] = []
        for font in fonts {
            items.append(.action(ContextMenuActionItem(text: font.title, textFont: .custom(font: font.uiFont(size: 17.0), height: 42.0, verticalOffset: font.title == "Noteworthy" ? -6.0 : nil), icon: { _ in return nil }, animationName: nil, action: { [weak self] f in
                f.dismissWithResult(.default)
                if let strongSelf = self, let captionsView = strongSelf.entitiesView.selectedEntityView as? DrawingCaptionsEntityView, let captionsEntity = captionsView.entity as? DrawingCaptionsEntity {
                    switch font {
                    case .sanFrancisco:
                        captionsEntity.payload.fontName = nil
                    case let .other(fontName, _):
                        captionsEntity.payload.fontName = fontName
                    }
                    strongSelf.captionsSettingsChanged(captionsView)
                    return
                }
                guard let strongSelf = self, let entityView = strongSelf.entitiesView.selectedEntityView as? DrawingTextEntityView, let textEntity = entityView.entity as? DrawingTextEntity else {
                    return
                }
                textEntity.font = font.font
                entityView.update()
                
                if let layout = strongSelf.validLayout {
                    strongSelf.containerLayoutUpdated(layout: layout, transition: .easeInOut(duration: 0.2))
                }
            })))
        }
        
        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }.withUpdated(theme: defaultDarkPresentationTheme)
        let contextController = makeContextController(presentationData: presentationData, source: .reference(ReferenceContentSource(sourceView: sourceView, contentArea: CGRect(origin: .zero, size: CGSize(width: validLayout.size.width, height: validLayout.size.height - (validLayout.inputHeight ?? 0.0))), customPosition: CGPoint(x: 0.0, y: 1.0))), items: .single(ContextController.Items(content: .list(items))))
        self.present(contextController, .window(.root), nil)
        self.currentFontPicker = contextController
        contextController.view.disablesInteractiveKeyboardGestureRecognizer = true
    }
    
    @discardableResult
    func dismissFontPicker() -> Bool {
        if let currentFontPicker = self.currentFontPicker {
            self.currentFontPicker = nil
            currentFontPicker.dismiss()
            return true
        }
        return false
    }
    
    private func toggleInputMode() {
        guard let entityView = self.entitiesView.selectedEntityView as? DrawingTextEntityView else {
            return
        }
        
        let textView = entityView.textView
        var shouldHaveInputView = false
        if textView.isFirstResponder {
            if textView.inputView == nil {
                shouldHaveInputView = true
            }
        } else {
            shouldHaveInputView = true
        }
        
        if shouldHaveInputView {
            let inputView = EntityInputView(
                context: self.context,
                isDark: true,
                areCustomEmojiEnabled: true,
                hideBackground: true,
                forceHasPremium: true
            )
            inputView.insertText = { [weak entityView] text in
                entityView?.insertText(text)
            }
            inputView.deleteBackwards = { [weak textView] in
                textView?.deleteBackward()
            }
            inputView.switchToKeyboard = { [weak self] in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.toggleInputMode()
            }
            textView.inputView = inputView
        } else {
            textView.inputView = nil
        }
        
        if textView.isFirstResponder {
            textView.reloadInputViews()
        } else {
            textView.becomeFirstResponder()
        }
        
        if let layout = self.validLayout {
            self.containerLayoutUpdated(layout: layout, transition: .immediate)
        }
    }
    
    public func containerLayoutUpdated(layout: ContainerViewLayout, transition: ComponentTransition) {
        self.validLayout = layout
        
        guard self.isActive else {
            return
        }
        
        if let entityView = self.entitiesView.selectedEntityView as? DrawingTextEntityView, let textEntity = entityView.entity as? DrawingTextEntity {
            var isFirstTime = true
            if let componentView = self.textEditAccessoryHost.view, componentView.superview != nil {
                isFirstTime = false
            }
            var accessoryBandMinX: CGFloat = 0.0
            var accessoryBandWidth = layout.size.width
            var accessoryWidth = layout.size.width
            if layout.safeInsets.left != layout.safeInsets.right {
                accessoryBandMinX = layout.safeInsets.left
                accessoryBandWidth = layout.size.width - layout.safeInsets.left - layout.safeInsets.right
            } else if let window = self.entitiesView.window, layout.size.width < window.bounds.width - 0.5 {
                let canvasFrame = self.entitiesView.convert(self.entitiesView.bounds, to: window)
                accessoryBandMinX = canvasFrame.midX - layout.size.width / 2.0
                accessoryWidth = window.bounds.width
            }
            UIView.performWithoutAnimation {
                let accessorySize = self.textEditAccessoryHost.update(
                    transition: isFirstTime ? .immediate : .easeInOut(duration: 0.2),
                    component: AnyComponent(
                        TextSettingsComponent(
                            color: textEntity.color,
                            style: DrawingTextStyle(style: textEntity.style),
                            animation: DrawingTextAnimation(animation: textEntity.animation),
                            alignment: DrawingTextAlignment(alignment: textEntity.alignment),
                            font: DrawingTextFont(font: textEntity.font),
                            isEmojiKeyboard: entityView.textView.inputView != nil,
                            tag: nil,
                            fontTag: fontTag,
                            presentColorPicker: { [weak self] in
                                guard let strongSelf = self, let entityView = strongSelf.entitiesView.selectedEntityView as? DrawingTextEntityView, let textEntity = entityView.entity as? DrawingTextEntity else {
                                    return
                                }
                                entityView.suspendEditing()
                                self?.presentColorPicker(initialColor: textEntity.color(in: entityView.selectedRange), dismissed: {
                                    entityView.resumeEditing()
                                })
                            },
                            presentFastColorPicker: { [weak self] buttonTag in
                                if let buttonView = self?.textEditAccessoryHost.findTaggedView(tag: buttonTag) {
                                    self?.presentFastColorPicker(sourceView: buttonView)
                                }
                            },
                            updateFastColorPickerPan: { [weak self] point in
                                self?.updateFastColorPickerPan(point)
                            },
                            dismissFastColorPicker: { [weak self] in
                                self?.dismissFastColorPicker()
                            },
                            toggleStyle: { [weak self] in
                                self?.dismissFontPicker()
                                guard let strongSelf = self, let entityView = strongSelf.entitiesView.selectedEntityView as? DrawingTextEntityView, let textEntity = entityView.entity as? DrawingTextEntity else {
                                    return
                                }
                                var nextStyle: DrawingTextEntity.Style
                                switch textEntity.style {
                                case .regular:
                                    nextStyle = .filled
                                case .filled:
                                    nextStyle = .semi
                                case .semi:
                                    nextStyle = .regular
                                case .stroke:
                                    nextStyle = .regular
                                case .blur:
                                    nextStyle = .regular
                                }
                                textEntity.style = nextStyle
                                entityView.update()
                                
                                if let layout = strongSelf.validLayout {
                                    strongSelf.containerLayoutUpdated(layout: layout, transition: .immediate)
                                }
                            },
                            toggleAnimation: { [weak self] in
                                self?.dismissFontPicker()
                                guard let strongSelf = self, let entityView = strongSelf.entitiesView.selectedEntityView as? DrawingTextEntityView, let textEntity = entityView.entity as? DrawingTextEntity else {
                                    return
                                }
                                var nextAnimation: DrawingTextEntity.Animation
                                switch textEntity.animation {
                                case .none:
                                    nextAnimation = .typing
                                case .typing:
                                    nextAnimation = .wiggle
                                case .wiggle:
                                    nextAnimation = .zoomIn
                                case .zoomIn:
                                    nextAnimation = .none
                                }
                                textEntity.animation = nextAnimation
                                entityView.update()
                                
                                if let layout = strongSelf.validLayout {
                                    strongSelf.containerLayoutUpdated(layout: layout, transition: .immediate)
                                }
                            },
                            toggleAlignment: { [weak self] in
                                self?.dismissFontPicker()
                                guard let strongSelf = self, let entityView = strongSelf.entitiesView.selectedEntityView as? DrawingTextEntityView, let textEntity = entityView.entity as? DrawingTextEntity else {
                                    return
                                }
                                var nextAlignment: DrawingTextEntity.Alignment
                                switch textEntity.alignment {
                                case .left:
                                    nextAlignment = .center
                                case .center:
                                    nextAlignment = .right
                                case .right:
                                    nextAlignment = .left
                                }
                                textEntity.alignment = nextAlignment
                                entityView.update()
                                
                                if let layout = strongSelf.validLayout {
                                    strongSelf.containerLayoutUpdated(layout: layout, transition: .immediate)
                                }
                            },
                            presentFontPicker: { [weak self] in
                                if let buttonView = self?.textEditAccessoryHost.findTaggedView(tag: fontTag) {
                                    self?.presentFontPicker(sourceView: buttonView)
                                }
                            },
                            toggleKeyboard: { [weak self] in
                                guard let strongSelf = self else {
                                    return
                                }
                                strongSelf.dismissFontPicker()
                                strongSelf.toggleInputMode()
                            }
                        )
                    ),
                    environment: {},
                    forceUpdate: true,
                    containerSize: CGSize(width: accessoryBandWidth, height: 44.0)
                )
                if let componentView = self.textEditAccessoryHost.view {
                    if componentView.superview == nil {
                        self.textEditAccessoryView.addSubview(componentView)
                    }
                    
                    self.textEditAccessoryView.frame = CGRect(origin: .zero, size: CGSize(width: accessoryWidth, height: accessorySize.height))
                    componentView.frame = CGRect(origin: CGPoint(x: accessoryBandMinX, y: 0.0), size: accessorySize)
                }
            }
        }
        
        self.updateCaptionsSettings()
    }
    
    private func captionsSettingsChanged(_ captionsView: DrawingCaptionsEntityView) {
        captionsView.updateContent()
        self.updateCaptionsSettings()
    }
    
    /// The captions' style panel: shown in `captionsSettingsContainer` while a captions object is selected, without a
    /// keyboard; every button acts on the selected captions at once.
    private func updateCaptionsSettings() {
        guard let container = self.captionsSettingsContainer, let captionsView = self.entitiesView.selectedEntityView as? DrawingCaptionsEntityView, let captionsEntity = captionsView.entity as? DrawingCaptionsEntity else {
            self.captionsSettingsHost.view?.removeFromSuperview()
            return
        }
        let payload = captionsEntity.payload
        
        let style: DrawingTextStyle
        switch payload.background {
        case .regular:
            style = .regular
        case .filled:
            style = .filled
        case .semi:
            style = .semi
        case .stroke:
            style = .stroke
        }
        let alignment: DrawingTextAlignment
        switch payload.alignment {
        case .left:
            alignment = .left
        case .center:
            alignment = .center
        case .right:
            alignment = .right
        }
        var font: DrawingTextFont = .sanFrancisco
        if let fontName = payload.fontName {
            font = DrawingToolsInteraction.pickerFonts.first(where: { value in
                if case let .other(name, _) = value {
                    return name == fontName
                }
                return false
            }) ?? .other(fontName, fontName)
        }
        let showsFont: Bool
        switch payload.animation {
        case .words, .typewriter:
            showsFont = false
        case .phrases, .highlight, .wordHighlight:
            showsFont = true
        }
        
        let size = self.captionsSettingsHost.update(
            transition: .immediate,
            component: AnyComponent(
                TextSettingsComponent(
                    color: captionsEntity.color,
                    style: style,
                    animation: .none,
                    alignment: alignment,
                    font: font,
                    isEmojiKeyboard: false,
                    tag: nil,
                    fontTag: captionsFontTag,
                    presentColorPicker: { [weak self] in
                        guard let self, let captionsView = self.entitiesView.selectedEntityView as? DrawingCaptionsEntityView else {
                            return
                        }
                        self.presentColorPicker(initialColor: captionsView.entity.color)
                    },
                    presentFastColorPicker: { [weak self] buttonTag in
                        if let self, let buttonView = self.captionsSettingsHost.findTaggedView(tag: buttonTag) {
                            self.presentFastColorPicker(sourceView: buttonView)
                        }
                    },
                    updateFastColorPickerPan: { [weak self] point in
                        self?.updateFastColorPickerPan(point)
                    },
                    dismissFastColorPicker: { [weak self] in
                        self?.dismissFastColorPicker()
                    },
                    toggleStyle: { [weak self] in
                        guard let self, let captionsView = self.entitiesView.selectedEntityView as? DrawingCaptionsEntityView, let captionsEntity = captionsView.entity as? DrawingCaptionsEntity else {
                            return
                        }
                        self.dismissFontPicker()
                        switch captionsEntity.payload.background {
                        case .regular:
                            captionsEntity.payload.background = .filled
                        case .filled:
                            captionsEntity.payload.background = .semi
                        case .semi:
                            captionsEntity.payload.background = .stroke
                        case .stroke:
                            captionsEntity.payload.background = .regular
                        }
                        self.captionsSettingsChanged(captionsView)
                    },
                    toggleAnimation: { [weak self] in
                        guard let self, let captionsView = self.entitiesView.selectedEntityView as? DrawingCaptionsEntityView, let captionsEntity = captionsView.entity as? DrawingCaptionsEntity else {
                            return
                        }
                        self.dismissFontPicker()
                        let all = CaptionsAnimation.allCases
                        let index = all.firstIndex(of: captionsEntity.payload.animation) ?? 0
                        captionsEntity.payload.animation = all[(index + 1) % all.count]
                        self.captionsSettingsChanged(captionsView)
                    },
                    toggleAlignment: { [weak self] in
                        guard let self, let captionsView = self.entitiesView.selectedEntityView as? DrawingCaptionsEntityView, let captionsEntity = captionsView.entity as? DrawingCaptionsEntity else {
                            return
                        }
                        self.dismissFontPicker()
                        switch captionsEntity.payload.alignment {
                        case .left:
                            captionsEntity.payload.alignment = .center
                        case .center:
                            captionsEntity.payload.alignment = .right
                        case .right:
                            captionsEntity.payload.alignment = .left
                        }
                        self.captionsSettingsChanged(captionsView)
                    },
                    presentFontPicker: { [weak self] in
                        if let self, let buttonView = self.captionsSettingsHost.findTaggedView(tag: captionsFontTag) {
                            self.presentFontPicker(sourceView: buttonView)
                        }
                    },
                    toggleKeyboard: nil,
                    animationIcon: captionsAnimationIcons[payload.animation],
                    showsFont: showsFont
                )
            ),
            environment: {},
            forceUpdate: true,
            containerSize: CGSize(width: container.bounds.width, height: 44.0)
        )
        if let componentView = self.captionsSettingsHost.view {
            if componentView.superview !== container {
                container.addSubview(componentView)
            }
            componentView.frame = CGRect(origin: CGPoint(x: floor((container.bounds.width - size.width) / 2.0), y: floor((container.bounds.height - size.height) / 2.0)), size: size)
        }
    }
}

private let captionsFontTag = GenericComponentViewTag()

/// The animation button's icons: one SF Symbol per caption animation (with a fallback name), made once.
/// The animation button's icons, drawn like the panel's other buttons: `TextSettingsComponent` shows every icon through
/// `Image` filling a 30×30 pt slot, so each symbol is drawn centred into a 30×30 canvas (a bare symbol image would be
/// stretched to 30×30) and scaled to fit 20×18 pt: about the alignment icon's height (18 pt) and a little above the
/// style icon's "A" (≈15 pt of ink in its 30 pt image), the same box for all five symbols.
private let captionsAnimationIconCanvas = CGSize(width: 30.0, height: 30.0)
private let captionsAnimationIconBox = CGSize(width: 20.0, height: 18.0)

private let captionsAnimationIcons: [CaptionsAnimation: UIImage] = {
    let configuration = UIImage.SymbolConfiguration(pointSize: 17.0, weight: .semibold)
    var result: [CaptionsAnimation: UIImage] = [:]
    for animation in CaptionsAnimation.allCases {
        let names: [String]
        switch animation {
        case .words:
            names = ["textformat.size.larger", "textformat.size"]
        case .typewriter:
            names = ["character.cursor.ibeam", "keyboard"]
        case .phrases:
            names = ["captions.bubble", "text.bubble"]
        case .highlight:
            names = ["highlighter", "pencil.tip"]
        case .wordHighlight:
            names = ["text.word.spacing", "character.textbox", "textformat"]
        }
        for name in names {
            if let symbol = UIImage(systemName: name, withConfiguration: configuration)?.withTintColor(.white, renderingMode: .alwaysOriginal), symbol.size.width > 0.0, symbol.size.height > 0.0 {
                let fit = min(captionsAnimationIconBox.width / symbol.size.width, captionsAnimationIconBox.height / symbol.size.height)
                let size = CGSize(width: symbol.size.width * fit, height: symbol.size.height * fit)
                let format = UIGraphicsImageRendererFormat()
                format.opaque = false
                result[animation] = UIGraphicsImageRenderer(size: captionsAnimationIconCanvas, format: format).image { _ in
                    symbol.draw(in: CGRect(x: (captionsAnimationIconCanvas.width - size.width) / 2.0, y: (captionsAnimationIconCanvas.height - size.height) / 2.0, width: size.width, height: size.height))
                }
                break
            }
        }
    }
    return result
}()
