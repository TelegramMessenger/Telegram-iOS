//
//  InvertedMatteLayer.swift
//  lottie-swift
//
//  Created by Brandon Withrow on 1/28/19.
//

import Foundation
import QuartzCore

/// A layer that inverses the alpha output of its input layer.
///
/// WARNING: This is experimental and probably not very performant.
final class InvertedMatteLayer: CALayer, CompositionLayerDelegate {

  // MARK: Lifecycle

  init(inputMatte: CompositionLayer) {
    self.inputMatte = inputMatte
    super.init()
    inputMatte.layerDelegate = self
    anchorPoint = .zero
    bounds = inputMatte.bounds
    setNeedsDisplay()
  }

  override init(layer: Any) {
    guard let layer = layer as? InvertedMatteLayer else {
      fatalError("init(layer:) wrong class.")
    }
    inputMatte = nil
    super.init(layer: layer)
  }

  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  // MARK: Internal

  let inputMatte: CompositionLayer?
  let wrapperLayer = CALayer()

  func frameUpdated(frame _: CGFloat) {
    // The matte is a bitmap of the input layer, so it has to be redrawn whenever that layer moves,
    // and at the resolution it ends up on screen at: this layer lives in composition units, which
    // the animation view scales up (a 30x30 composition shown at 92pt would otherwise be masked
    // by a 30px bitmap).
    let unit = convert(CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0), to: nil)
    var scale = max(unit.width, unit.height) * (inputMatte?.renderScale ?? 1.0)
    if !scale.isFinite || scale < 1.0 {
      scale = max(1.0, inputMatte?.renderScale ?? 1.0)
    }
    let maxSide = max(1.0, max(bounds.width, bounds.height))
    scale = min(scale, max(1.0, 2048.0 / maxSide))
    if abs(contentsScale - scale) > 0.01 {
      contentsScale = scale
    }
    setNeedsDisplay()
    displayIfNeeded()
  }

  override func draw(in ctx: CGContext) {
    guard let inputMatte = inputMatte else { return }
    guard let fillColor = CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [0, 0, 0, 1])
    else { return }
    ctx.setFillColor(fillColor)
    ctx.fill(bounds)
    ctx.setBlendMode(.destinationOut)
    inputMatte.render(in: ctx)
  }

}
