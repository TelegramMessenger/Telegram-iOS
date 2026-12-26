import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore
import Photos
import Display
import UniformTypeIdentifiers
import DeviceAccess
import AccountContext
import LegacyComponents
import AlertComponent
import TelegramPresentationData

public enum FetchMediaDataState {
    case progress(Float)
    case data(EngineMediaResource.ResourceData)
}

public func fetchMediaData(context: AccountContext, userLocation: MediaResourceUserLocation, customUserContentType: MediaResourceUserContentType? = nil, mediaReference: AnyMediaReference, forceVideo: Bool = false) -> Signal<(FetchMediaDataState, Bool), NoError> {
    var resource: TelegramMediaResource?
    var isImage = true
    var fileExtension: String?
    var userContentType: MediaResourceUserContentType = .other
    if let image = mediaReference.media as? TelegramMediaImage {
        userContentType = .image
        if let video = image.videoRepresentations.last, forceVideo {
            resource = video.resource
            isImage = false
        } else if let representation = largestImageRepresentation(image.representations) {
            resource = representation.resource
        }
    } else if let file = mediaReference.media as? TelegramMediaFile {
        userContentType = MediaResourceUserContentType(file: file)
        resource = file.resource
        if file.isVideo || file.mimeType.hasPrefix("video/") {
            isImage = false
        }
        let maybeExtension = ((file.fileName ?? "") as NSString).pathExtension
        if !maybeExtension.isEmpty {
            fileExtension = maybeExtension
        }
    } else if let webpage = mediaReference.media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content {
        if let file = content.file {
            resource = file.resource
            if file.isVideo {
                isImage = false
            }
        } else if let image = content.image {
            if let representation = largestImageRepresentation(image.representations) {
                resource = representation.resource
            }
        }
    }
    if let customUserContentType {
        userContentType = customUserContentType
    }

    if let resource = resource {
        let engineResource = EngineMediaResource(resource)
        let fetchedData: Signal<FetchMediaDataState, NoError> = Signal { subscriber in
            let fetched = context.engine.resources.fetch(
                reference: mediaReference.resourceReference(resource),
                userLocation: userLocation,
                userContentType: userContentType
            ).start(error: { _ in
                subscriber.putCompletion()
            })
            let status = context.engine.resources.status(resource: engineResource).start(next: { status in
                switch status {
                    case .Local:
                        subscriber.putNext(.progress(1.0))
                    case .Remote:
                        subscriber.putNext(.progress(0.0))
                    case let .Fetching(_, progress):
                        subscriber.putNext(.progress(progress))
                    case let .Paused(progress):
                        subscriber.putNext(.progress(progress))
                }
            })
            let data = context.engine.resources.data(
                resource: engineResource,
                pathExtension: fileExtension,
                waitUntilFetchStatus: true
            ).start(next: { next in
                subscriber.putNext(.data(next))
            }, completed: {
                subscriber.putCompletion()
            })
            return ActionDisposable {
                fetched.dispose()
                status.dispose()
                data.dispose()
            }
        }
        return fetchedData
        |> map { data in
            return (data, isImage)
        }
    } else {
        return .complete()
    }
}

public enum SaveToCameraRollError {
    case accessDenied
    case failed(count: Int = 1, total: Int = 1)
}

/// DeviceAccess already presents the Settings prompt when permission is denied.
public func presentSaveToCameraRollError(context: AccountContext, error: SaveToCameraRollError) {
    guard case let .failed(count, total) = error else {
        return
    }
    let strings = context.sharedContext.currentPresentationData.with { $0.strings }
    let text = total == 1 ? strings.Gallery_SaveFailed : strings.Gallery_SaveBatchFailed("\(count)", "\(total)").string
    context.sharedContext.presentGlobalController(AlertScreen(context: context, text: text, actions: [
        .init(title: strings.Common_OK, type: .default)
    ]), nil)
}

// Only the first complete resource can start a save. Finishing without one (including
// an unsupported reference) must not complete the save signal successfully.
private func cameraRollResource(_ source: Signal<(FetchMediaDataState, Bool), NoError>) -> Signal<(FetchMediaDataState, Bool), SaveToCameraRollError> {
    return source
    // Status and data arrive on different queues. Serialize them before take forwards
    // the file and completes, or a racing progress update can cancel the import.
    |> deliverOnMainQueue
    |> castError(SaveToCameraRollError.self)
    |> then(.fail(.failed()))
    |> take(until: { state, _ in
        if case let .data(data) = state {
            return SignalTakeAction(passthrough: data.isComplete, complete: data.isComplete)
        }
        return SignalTakeAction(passthrough: true, complete: false)
    })
}

private func cameraRollAccess(context: AccountContext) -> Signal<Bool, NoError> {
    return Signal { subscriber in
        DeviceAccess.authorizeAccess(to: .mediaLibrary(.save), presentationData: context.sharedContext.currentPresentationData.with { $0 }, present: { controller, arguments in
            context.sharedContext.presentGlobalController(controller, arguments)
        }, openSettings: context.sharedContext.applicationBindings.openSettings, { authorized in
            subscriber.putNext(authorized)
            subscriber.putCompletion()
        })
        return EmptyDisposable
    }
}

/// Ask for access only when the first file is ready. All items in this save share the answer.
public func saveToCameraRoll(context: AccountContext, items: [(MediaResourceUserLocation, AnyMediaReference)], sequential: Bool) -> Signal<Float, SaveToCameraRollError> {
    return deferred {
        let access = Promise<Bool>(initializeOnFirstAccess: cameraRollAccess(context: context))
        let saves = items.map { location, reference in
            return saveMediaToCameraRoll(context: context, userLocation: location, mediaReference: reference, access: access.get() |> take(1))
        }
        return cameraRollBatch(saves, sequential: sequential)
    }
}

// A rejected item must neither stop the next story nor dispose the other downloads in a share.
private func cameraRollBatch(_ saves: [Signal<Float, SaveToCameraRollError>], sequential: Bool) -> Signal<Float, SaveToCameraRollError> {
    guard saves.count > 1 else {
        return saves.first ?? .fail(.failed())
    }
    return deferred {
        var failedCount = 0
        let items = saves.map { save in
            return save
            |> deliverOnMainQueue
            |> `catch` { error -> Signal<Float, SaveToCameraRollError> in
                guard case .failed = error else {
                    return .fail(error)
                }
                failedCount += 1
                return .single(1.0)
            }
        }
        let result = deferred { () -> Signal<Float, SaveToCameraRollError> in
            if failedCount == 0 {
                return .single(1.0)
            }
            return .fail(.failed(count: failedCount, total: saves.count))
        }
        if sequential {
            let progress: Signal<Float, SaveToCameraRollError> = items.enumerated().reduce(.single(0.0)) { previous, item in
                return previous |> then(item.element |> map { (Float(item.offset) + $0) / Float(items.count) })
            }
            return progress |> filter { $0 < 1.0 } |> then(result)
        } else {
            // The share sheet only needs the final result, not every download update.
            return combineLatest(items.map { $0 |> takeLast }) |> mapToSignal { _ in result }
        }
    }
}

/// Emits download progress, followed by 1.0 and completion only after Photos adds the asset.
public func saveToCameraRoll(context: AccountContext, userLocation: MediaResourceUserLocation, customUserContentType: MediaResourceUserContentType? = nil, mediaReference: AnyMediaReference, video: AnyMediaReference? = nil) -> Signal<Float, SaveToCameraRollError> {
    return saveMediaToCameraRoll(context: context, userLocation: userLocation, customUserContentType: customUserContentType, mediaReference: mediaReference, video: video, access: cameraRollAccess(context: context))
}

private func saveMediaToCameraRoll(context: AccountContext, userLocation: MediaResourceUserLocation, customUserContentType: MediaResourceUserContentType? = nil, mediaReference: AnyMediaReference, video: AnyMediaReference? = nil, access: Signal<Bool, NoError>) -> Signal<Float, SaveToCameraRollError> {
    func resource(_ reference: AnyMediaReference) -> Signal<(FetchMediaDataState, Bool), SaveToCameraRollError> {
        return cameraRollResource(fetchMediaData(context: context, userLocation: userLocation, customUserContentType: customUserContentType, mediaReference: reference))
    }

    let videoData: Signal<FetchMediaDataState?, SaveToCameraRollError>
    if let video {
        videoData = resource(video) |> map { state, _ in state }
    } else {
        videoData = .single(nil)
    }

    return combineLatest(queue: .mainQueue(), resource(mediaReference), videoData)
    |> mapToSignal { media, video -> Signal<Float, SaveToCameraRollError> in
        let (state, isImage) = media
        let pairedVideo: EngineMediaResource.ResourceData?
        switch video {
        case let .progress(value)?:
            return .single(value * 0.95)
        case let .data(data)?:
            pairedVideo = data
        case nil:
            pairedVideo = nil
        }

        switch state {
        case let .progress(value):
            // Reserve 1.0 for the PhotoKit completion handler.
            return .single(min(0.99, pairedVideo == nil ? value : 0.95 + 0.05 * value))
        case let .data(data):
            return cameraRollImport(access: access) { subscriber, pending in
                Queue.concurrentDefaultQueue().async {
                    guard pending.with({ $0 }) else {
                        return
                    }
                    if isImage {
                        saveImageToCameraRoll(data: data, pairedVideo: pairedVideo, subscriber: subscriber, pending: pending)
                    } else {
                        guard let file = data.lease(fileName: "video.mp4") else {
                            subscriber.putError(.failed())
                            return
                        }
                        savePhotoLibraryAsset(subscriber: subscriber, pending: pending, create: {
                            return PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: file.url) != nil
                        }, cleanup: file.release)
                    }
                }
            }
        }
    }
}

private func cameraRollImport(access: Signal<Bool, NoError>, prepare: @escaping (Subscriber<Float, SaveToCameraRollError>, Atomic<Bool>) -> Void) -> Signal<Float, SaveToCameraRollError> {
    return Signal { subscriber in
        let pending = Atomic(value: true)
        let authorization = access.start(next: { authorized in
            guard authorized else {
                subscriber.putError(.accessDenied)
                return
            }
            prepare(subscriber, pending)
        })
        return ActionDisposable {
            let _ = pending.swap(false)
            authorization.dispose()
        }
    }
}

private func saveImageToCameraRoll(data: EngineMediaResource.ResourceData, pairedVideo: EngineMediaResource.ResourceData?, subscriber: Subscriber<Float, SaveToCameraRollError>, pending: Atomic<Bool>) {
    guard let imageData = data.read() else {
        subscriber.putError(.failed())
        return
    }
    guard let pairedVideo else {
        savePhotoLibraryAsset(subscriber: subscriber, pending: pending, create: {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: imageData, options: nil)
            return true
        })
        return
    }

    let id = UUID().uuidString
    guard let jpeg = addAssetIdentifierToJPEG(imageData, assetIdentifier: id), let input = pairedVideo.lease(fileName: "video.mp4") else {
        subscriber.putError(.failed())
        return
    }
    guard pending.with({ $0 }) else {
        return
    }
    let output = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("\(id).mov")
    addAssetIdentifierToVideo(inputURL: input.url, outputURL: output, assetIdentifier: id) { success in
        input.release()
        guard success else {
            try? FileManager.default.removeItem(at: output)
            subscriber.putError(.failed())
            return
        }
        savePhotoLibraryAsset(subscriber: subscriber, pending: pending, create: {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, data: jpeg, options: nil)
            request.addResource(with: .pairedVideo, fileURL: output, options: nil)
            return true
        }, cleanup: {
            try? FileManager.default.removeItem(at: output)
        })
    }
}

private func savePhotoLibraryAsset(
    subscriber: Subscriber<Float, SaveToCameraRollError>,
    pending: Atomic<Bool>,
    create: @escaping () -> Bool,
    cleanup: @escaping () -> Void = {}
) {
    // Cancellation and submission compete for the same pending operation. Once handed
    // to Photos, a change can't be recalled and its completion must still run cleanup.
    guard pending.swap(false) else {
        cleanup()
        return
    }
    // PhotoKit can successfully commit an empty change block if it rejected the video.
    let requested = Atomic(value: false)
    PHPhotoLibrary.shared().performChanges({
        let _ = requested.swap(create())
    }, completionHandler: { success, error in
        cleanup()
        if requested.with({ $0 }) && success && error == nil {
            subscriber.putNext(1.0)
            subscriber.putCompletion()
        } else {
            subscriber.putError(.failed())
        }
    })
}

public func copyToPasteboard(context: AccountContext, userLocation: MediaResourceUserLocation, mediaReference: AnyMediaReference) -> Signal<Void, NoError> {
    return fetchMediaData(context: context, userLocation: userLocation, mediaReference: mediaReference)
    |> mapToSignal { state, isImage -> Signal<Void, NoError> in
        if case let .data(data) = state, data.isComplete {
            return Signal<Void, NoError> { subscriber in
                let pasteboard = UIPasteboard.general

                if mediaReference.media is TelegramMediaImage {
                    if let fileData = try? Data(contentsOf: URL(fileURLWithPath: data.path), options: .mappedIfSafe) {
                        pasteboard.setData(fileData, forPasteboardType: UTType.jpeg.identifier)
                    }
                }
                subscriber.putNext(Void())
                subscriber.putCompletion()

                return EmptyDisposable
            }
        } else {
            return .complete()
        }
    }
    |> mapToSignal { _ -> Signal<Void, NoError> in return .complete() }
}

private func addAssetIdentifierToJPEG(_ imageData: Data, assetIdentifier: String) -> Data? {
    guard let source = CGImageSourceCreateWithData(imageData as CFData, nil), let uti = CGImageSourceGetType(source), let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        return nil
    }

    let mutableData = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(mutableData, uti, 1, nil) else {
        return nil
    }

    var metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] ?? [:]

    var maker = metadata[kCGImagePropertyMakerAppleDictionary as String] as? [String: Any] ?? [:]
    maker["17"] = assetIdentifier
    metadata[kCGImagePropertyMakerAppleDictionary as String] = maker

    CGImageDestinationAddImage(destination, cgImage, metadata as CFDictionary)
    guard CGImageDestinationFinalize(destination) else {
        return nil
    }

    return mutableData as Data
}

private func addAssetIdentifierToVideo(inputURL: URL, outputURL: URL, assetIdentifier: String, completion: @escaping (Bool) -> Void) {
    let asset = AVAsset(url: inputURL)

    guard let exportSession = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
        completion(false)
        return
    }

    let identifierItem = AVMutableMetadataItem()
    identifierItem.keySpace = .quickTimeMetadata
    identifierItem.key = AVMetadataKey.quickTimeMetadataKeyContentIdentifier as NSString
    identifierItem.value = assetIdentifier as NSString

    let stillImageTimeItem = AVMutableMetadataItem()
    let keyStillImageTime = "com.apple.quicktime.still-image-time"
    let keySpaceQuickTimeMetadata = "mdta"
    stillImageTimeItem.key = keyStillImageTime as (NSCopying & NSObjectProtocol)?
    stillImageTimeItem.keySpace = AVMetadataKeySpace(rawValue: keySpaceQuickTimeMetadata)
    stillImageTimeItem.value = 0 as (NSCopying & NSObjectProtocol)?
    stillImageTimeItem.dataType = "com.apple.metadata.datatype.int8"

    exportSession.outputURL = outputURL
    exportSession.outputFileType = .mov
    exportSession.metadata = [identifierItem, stillImageTimeItem]
    exportSession.shouldOptimizeForNetworkUse = true

    exportSession.exportAsynchronously {
        completion(exportSession.status == .completed)
    }
}
