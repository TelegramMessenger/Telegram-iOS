import UIKit
import XCTest
import RasterizedCompositionComponent

final class RasterizedCompositionLayerTests: XCTestCase {
    private func makeImage(_ color: UIColor) -> UIImage {
        return UIGraphicsImageRenderer(size: CGSize(width: 10.0, height: 10.0)).image { context in
            color.setFill()
            context.fill(CGRect(x: 0.0, y: 0.0, width: 10.0, height: 10.0))
        }
    }
    
    func testContentsChangedTogetherWithAnimationAreRasterizedAfterIt() throws {
        let layer = RasterizedCompositionMonochromeLayer()
        layer.frame = CGRect(x: 0.0, y: 0.0, width: 10.0, height: 10.0)
        let imageLayer = RasterizedCompositionImageLayer()
        imageLayer.frame = layer.bounds
        imageLayer.image = self.makeImage(.white)
        layer.contentsLayer.addSublayer(imageLayer)
        layer.layoutIfNeeded()
        
        XCTAssertFalse(layer.rasterizedLayer.isHidden)
        let initialContents = try XCTUnwrap(layer.rasterizedLayer.contents) as AnyObject
        
        imageLayer.image = self.makeImage(.black)
        let animation = CABasicAnimation(keyPath: "position")
        animation.fromValue = NSValue(cgPoint: CGPoint())
        animation.duration = 10.0
        imageLayer.add(animation, forKey: "position")
        layer.layoutIfNeeded()
        
        XCTAssertTrue(layer.rasterizedLayer.isHidden)
        XCTAssertEqual(layer.maskedLayer.opacity, 1.0)
        
        imageLayer.removeAllAnimations()
        layer.layoutIfNeeded()
        
        XCTAssertFalse(layer.rasterizedLayer.isHidden)
        XCTAssertEqual(layer.maskedLayer.opacity, 0.0)
        let updatedContents = try XCTUnwrap(layer.rasterizedLayer.contents) as AnyObject
        XCTAssertFalse(initialContents === updatedContents)
    }
}
