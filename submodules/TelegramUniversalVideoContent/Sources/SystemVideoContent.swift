import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramAudio
import LegacyComponents
import UniversalMediaPlayer
import AccountContext
import PhotoResources
import RangeSet
import CoreMedia
import AVFoundation

public final class SystemVideoContent: UniversalVideoContent {
    public let id: AnyHashable
    let userLocation: MediaResourceUserLocation
    let url: String
    let fallbackUrl: String?
    let imageReference: ImageMediaReference?
    let externalCoverUrl: String?
    public let dimensions: CGSize
    public let duration: Double
    public let loopVideo: Bool
    public let initiallyMuted: Bool
    public var isAnimated: Bool { self.loopVideo && self.initiallyMuted }
    
    public init(userLocation: MediaResourceUserLocation, url: String, imageReference: ImageMediaReference? = nil, externalCoverUrl: String? = nil, fallbackUrl: String? = nil, dimensions: CGSize, duration: Double, loopVideo: Bool = false, initiallyMuted: Bool = false) {
        self.id = AnyHashable(url)
        self.url = url
        self.fallbackUrl = fallbackUrl
        self.userLocation = userLocation
        self.imageReference = imageReference
        self.externalCoverUrl = externalCoverUrl
        self.dimensions = (dimensions.width.isFinite && dimensions.height.isFinite && dimensions.width > 0.0 && dimensions.height > 0.0) ? dimensions : CGSize(width: 640.0, height: 640.0)
        self.duration = (duration.isFinite && !duration.isNaN && duration >= 0.0) ? duration : 0.0
        self.loopVideo = loopVideo
        self.initiallyMuted = initiallyMuted
    }
    
    public func makeContentNode(context: AccountContext, postbox: Postbox, audioSession: ManagedAudioSession) -> UniversalVideoContentNode & ASDisplayNode {
        return SystemVideoContentNode(postbox: postbox, audioSessionManager: audioSession, userLocation: self.userLocation, url: self.url, fallbackUrl: self.fallbackUrl, imageReference: self.imageReference, externalCoverUrl: self.externalCoverUrl, intrinsicDimensions: self.dimensions, approximateDuration: self.duration, loopVideo: self.loopVideo, initiallyMuted: self.initiallyMuted)
    }
}

private final class SystemVideoContentNode: ASDisplayNode, UniversalVideoContentNode {
    private let url: String
    private let fallbackUrl: String?
    private var didSwitchToFallback = false
    private var intrinsicDimensions: CGSize
    private let approximateDuration: Double
    private var isSoundEnabled: Bool
    private var isSoundMuted: Bool
    private var baseRate: Double = 1.0
    private var actionAtEnd: MediaPlayerPlayOnceWithSoundActionAtEnd
    private var externalCoverTask: URLSessionDataTask?
    
    private let audioSessionManager: ManagedAudioSession
    private let audioSessionDisposable = MetaDisposable()
    private var hasAudioSession = false
    
    private let playbackCompletedListeners = Bag<() -> Void>()
    
    private var initializedStatus = false
    private var statusValue = MediaPlayerStatus(generationTimestamp: 0.0, duration: 0.0, dimensions: CGSize(), timestamp: 0.0, baseRate: 1.0, seekId: 0, status: .buffering(initial: true, whilePlaying: false, progress: 0.0, display: true), soundEnabled: true)
    private var isBuffering = true
    private let _status = ValuePromise<MediaPlayerStatus>()
    var status: Signal<MediaPlayerStatus, NoError> {
        return self._status.get()
    }
    
    private let _bufferingStatus = Promise<(RangeSet<Int64>, Int64)?>()
    var bufferingStatus: Signal<(RangeSet<Int64>, Int64)?, NoError> {
        return self._bufferingStatus.get()
    }
    
    var isNativePictureInPictureActive: Signal<Bool, NoError> {
        return .single(false)
    }
    
    private let _ready = Promise<Void>()
    var ready: Signal<Void, NoError> {
        return self._ready.get()
    }
    
    private let _preloadCompleted = ValuePromise<Bool>()
    var preloadCompleted: Signal<Bool, NoError> {
        return self._preloadCompleted.get()
    }
    
    private let imageNode: TransformImageNode
    private var playerItem: AVPlayerItem?
    private let player: AVPlayer
    private let playerNode: ASDisplayNode
    
    private var loadProgressDisposable: Disposable?
    private var statusDisposable: Disposable?
    
    private var didBeginPlaying = false
    
    private var didPlayToEndTimeObserver: NSObjectProtocol?
    private var timeObserver: Any?
    
    private var seekId: Int = 0
    
    init(postbox: Postbox, audioSessionManager: ManagedAudioSession, userLocation: MediaResourceUserLocation, url: String, fallbackUrl: String?, imageReference: ImageMediaReference?, externalCoverUrl: String?, intrinsicDimensions: CGSize, approximateDuration: Double, loopVideo: Bool, initiallyMuted: Bool) {
        self.audioSessionManager = audioSessionManager
        
        self.url = url
        self.fallbackUrl = fallbackUrl
        self.intrinsicDimensions = intrinsicDimensions
        self.approximateDuration = approximateDuration
        self.isSoundEnabled = !initiallyMuted
        self.isSoundMuted = initiallyMuted
        self.actionAtEnd = loopVideo ? .loop : .stop
        
        self.imageNode = TransformImageNode()
        
        let player = AVPlayer()
        self.player = player
        self.player.isMuted = initiallyMuted
        
        self.playerNode = ASDisplayNode()
        self.playerNode.setLayerBlock({
            let layer = AVPlayerLayer(player: player)
            layer.videoGravity = .resizeAspect
            return layer
        })
        
        self.playerNode.frame = CGRect(origin: CGPoint(), size: intrinsicDimensions)
        self.isBuffering = true
        
        super.init()
        
        if let imageReference = imageReference {
            self.imageNode.setSignal(chatMessagePhoto(postbox: postbox, userLocation: userLocation, photoReference: imageReference))
        } else if let coverStr = externalCoverUrl, let coverUrl = URL(string: coverStr) {
            let task = URLSession.shared.dataTask(with: coverUrl) { [weak self] data, _, _ in
                guard let data = data, let img = UIImage(data: data), let cg = img.cgImage else { return }
                Queue.mainQueue().async {
                    self?.imageNode.setSignal(.single({ args in
                        let ctx = DrawingContext(size: args.drawingSize, clear: true)
                        let r = args.drawingRect, fill = CGSize(width: cg.width, height: cg.height).aspectFilled(r.size)
                        ctx.withFlippedContext { $0.draw(cg, in: CGRect(x: r.midX - fill.width / 2.0, y: r.midY - fill.height / 2.0, width: fill.width, height: fill.height)) }
                        return ctx
                    }))
                }
            }
            self.externalCoverTask = task
            task.resume()
        }
        
        self.addSubnode(self.imageNode)
        self.addSubnode(self.playerNode)
        self.player.actionAtItemEnd = .pause
        
        self.imageNode.imageUpdated = { [weak self] _ in
            self?._ready.set(.single(Void()))
        }
        
        self.player.addObserver(self, forKeyPath: "rate", options: [], context: nil)
        if let mediaUrl = URL(string: url) {
            self.attachItem(mediaUrl)
        } else {
            self._ready.set(.single(Void()))
        }
        
        self._bufferingStatus.set(.single(nil))
        self._status.set(self.statusValue)
        
        self.timeObserver = self.player.addPeriodicTimeObserver(forInterval: CMTimeMake(value: 1, timescale: 10), queue: DispatchQueue.main) { [weak self] time in
            guard let strongSelf = self else { return }
            let sec = CMTimeGetSeconds(time)
            if sec.isFinite && !sec.isNaN {
                strongSelf.statusValue = MediaPlayerStatus(generationTimestamp: 0.0, duration: strongSelf.validDuration(), dimensions: strongSelf.intrinsicDimensions, timestamp: max(0.0, sec), baseRate: strongSelf.baseRate, seekId: strongSelf.seekId, status: strongSelf.statusValue.status, soundEnabled: strongSelf.isSoundEnabled && !strongSelf.isSoundMuted)
                strongSelf._status.set(strongSelf.statusValue)
            }
        }
    }
    
    private func detachItem() {
        if let item = self.playerItem {
            item.removeObserver(self, forKeyPath: "status")
            item.removeObserver(self, forKeyPath: "presentationSize")
            item.removeObserver(self, forKeyPath: "playbackBufferEmpty")
            item.removeObserver(self, forKeyPath: "playbackLikelyToKeepUp")
            item.removeObserver(self, forKeyPath: "playbackBufferFull")
        }
        if let observer = self.didPlayToEndTimeObserver {
            NotificationCenter.default.removeObserver(observer)
            self.didPlayToEndTimeObserver = nil
        }
    }
    
    private func attachItem(_ mediaUrl: URL) {
        self.detachItem()
        let item = AVPlayerItem(url: mediaUrl)
        self.playerItem = item
        self.player.replaceCurrentItem(with: item)
        item.addObserver(self, forKeyPath: "status", options: .new, context: nil)
        item.addObserver(self, forKeyPath: "presentationSize", options: .new, context: nil)
        item.addObserver(self, forKeyPath: "playbackBufferEmpty", options: .new, context: nil)
        item.addObserver(self, forKeyPath: "playbackLikelyToKeepUp", options: .new, context: nil)
        item.addObserver(self, forKeyPath: "playbackBufferFull", options: .new, context: nil)
        self.didPlayToEndTimeObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            guard let strongSelf = self else { return }
            for f in strongSelf.playbackCompletedListeners.copyItems() { f() }
            switch strongSelf.actionAtEnd {
            case .loop: strongSelf.player.seek(to: .zero); strongSelf.play()
            case .loopDisablingSound: strongSelf.setSoundEnabled(false); strongSelf.player.seek(to: .zero); strongSelf.play()
            case .stop, .repeatIfNeeded: strongSelf.pause(); strongSelf.player.seek(to: .zero)
            }
        }
    }
    
    private func validDuration() -> Double {
        if let currentItem = self.player.currentItem {
            let d = CMTimeGetSeconds(currentItem.duration)
            if d.isFinite && !d.isNaN && d > 0.0 { return d }
        }
        return self.approximateDuration
    }
    
    deinit {
        self.externalCoverTask?.cancel()
        if let timeObserver = self.timeObserver {
            self.player.removeTimeObserver(timeObserver)
        }
        self.player.removeObserver(self, forKeyPath: "rate")
        self.detachItem()
        
        self.audioSessionDisposable.dispose()
        
        self.loadProgressDisposable?.dispose()
        self.statusDisposable?.dispose()
    }
    
    override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey : Any]?, context: UnsafeMutableRawPointer?) {
        if !Queue.mainQueue().isCurrent() {
            Queue.mainQueue().async { [weak self] in self?.observeValue(forKeyPath: keyPath, of: object, change: change, context: context) }
            return
        }
        if keyPath == "status", let item = self.playerItem {
            if item.status == .readyToPlay {
                self._ready.set(.single(Void()))
            } else if item.status == .failed, !self.didSwitchToFallback, let fb = self.fallbackUrl, let fbUrl = URL(string: fb) {
                self.didSwitchToFallback = true
                self.attachItem(fbUrl)
                self.play()
                return
            }
        } else if keyPath == "presentationSize", let item = self.playerItem {
            let s = item.presentationSize
            if s.width.isFinite && s.height.isFinite && s.width > 0.0 && s.height > 0.0 { self.intrinsicDimensions = s }
        } else if keyPath == "playbackBufferEmpty" {
            self.isBuffering = true
        } else if keyPath == "playbackLikelyToKeepUp" || keyPath == "playbackBufferFull" {
            self.isBuffering = false
            self._ready.set(.single(Void()))
            if !self.didBeginPlaying { self.didBeginPlaying = true; self.play() }
        }
        let isPlaying = !self.player.rate.isZero
        let status: MediaPlayerPlaybackStatus = self.isBuffering ? .buffering(initial: !self.didBeginPlaying, whilePlaying: isPlaying, progress: 0.0, display: true) : (isPlaying ? .playing : .paused)
        self.statusValue = MediaPlayerStatus(generationTimestamp: 0.0, duration: self.validDuration(), dimensions: self.intrinsicDimensions, timestamp: self.statusValue.timestamp, baseRate: self.baseRate, seekId: self.seekId, status: status, soundEnabled: self.isSoundEnabled && !self.isSoundMuted)
        self._status.set(self.statusValue)
    }
    
    func updateLayout(size: CGSize, actualSize: CGSize, transition: ContainedViewLayoutTransition) {
        transition.updateFrame(node: self.playerNode, frame: CGRect(origin: CGPoint(), size: size))
        
        transition.updateFrame(node: self.imageNode, frame: CGRect(origin: CGPoint(), size: size))
        
        let makeImageLayout = self.imageNode.asyncLayout()
        let applyImageLayout = makeImageLayout(TransformImageArguments(corners: ImageCorners(), imageSize: size, boundingSize: size, intrinsicInsets: UIEdgeInsets()))
        applyImageLayout()
    }
    
    func play() {
        assert(Queue.mainQueue().isCurrent())
        if !self.initializedStatus {
            self._status.set(MediaPlayerStatus(generationTimestamp: 0.0, duration: self.approximateDuration, dimensions: self.intrinsicDimensions, timestamp: 0.0, baseRate: self.baseRate, seekId: self.seekId, status: .buffering(initial: true, whilePlaying: true, progress: 0.0, display: true), soundEnabled: self.isSoundEnabled && !self.isSoundMuted))
        }
        self.player.isMuted = !self.isSoundEnabled || self.isSoundMuted
        let startPlayback: () -> Void = { [weak self] in
            guard let self else { return }
            self.player.play()
            if abs(self.baseRate - 1.0) > 0.01 { self.player.rate = Float(self.baseRate) }
        }
        if self.player.isMuted || self.hasAudioSession {
            startPlayback()
        } else {
            self.audioSessionDisposable.set(self.audioSessionManager.push(audioSessionType: .play(mixWithOthers: false), activate: { [weak self] _ in
                self?.hasAudioSession = true
                startPlayback()
            }, deactivate: { [weak self] _ in
                self?.hasAudioSession = false
                self?.player.pause()
                return .complete()
            }))
        }
    }
    
    func pause() {
        assert(Queue.mainQueue().isCurrent())
        if !self.initializedStatus {
            self._status.set(MediaPlayerStatus(generationTimestamp: 0.0, duration: self.approximateDuration, dimensions: self.intrinsicDimensions, timestamp: 0.0, baseRate: self.baseRate, seekId: self.seekId, status: .paused, soundEnabled: self.isSoundEnabled && !self.isSoundMuted))
        }
        self.player.pause()
    }
    
    func togglePlayPause() {
        assert(Queue.mainQueue().isCurrent())
        if self.player.rate.isZero {
            self.play()
        } else {
            self.pause()
        }
    }
    
    func setSoundEnabled(_ value: Bool) {
        assert(Queue.mainQueue().isCurrent())
        self.isSoundEnabled = value
        self.player.isMuted = !self.isSoundEnabled || self.isSoundMuted
        if value && !self.isSoundMuted && !self.player.rate.isZero && !self.hasAudioSession { self.play() }
    }
    
    func seek(_ timestamp: Double) {
        assert(Queue.mainQueue().isCurrent())
        guard timestamp.isFinite && !timestamp.isNaN else { return }
        self.seekId += 1
        self.player.seek(to: CMTime(seconds: max(0.0, timestamp), preferredTimescale: 1000))
    }
    
    func playOnceWithSound(playAndRecord: Bool, seek: MediaPlayerSeek, actionAtEnd: MediaPlayerPlayOnceWithSoundActionAtEnd) {
        self.isSoundEnabled = true; self.isSoundMuted = false; self.actionAtEnd = actionAtEnd
        if case .start = seek { self.seek(0.0) } else if case let .timecode(t) = seek { self.seek(t) }
        self.play()
    }
    
    func setSoundMuted(soundMuted: Bool) {
        self.isSoundMuted = soundMuted
        self.player.isMuted = !self.isSoundEnabled || self.isSoundMuted
    }
    
    func continueWithOverridingAmbientMode(isAmbient: Bool) {
        self.setSoundEnabled(!isAmbient)
    }
    
    func setForceAudioToSpeaker(_ forceAudioToSpeaker: Bool) {
    }
    
    func continuePlayingWithoutSound(actionAtEnd: MediaPlayerPlayOnceWithSoundActionAtEnd) {
        self.isSoundEnabled = false; self.player.isMuted = true; self.actionAtEnd = actionAtEnd
        self.play()
    }
    
    func setContinuePlayingWithoutSoundOnLostAudioSession(_ value: Bool) {   
    }
    
    func setBaseRate(_ baseRate: Double) {
        guard baseRate.isFinite && baseRate > 0.0 else { return }
        self.baseRate = baseRate
        if !self.player.rate.isZero { self.player.rate = Float(baseRate) }
    }
    
    func setVideoQuality(_ videoQuality: UniversalVideoContentVideoQuality) {
    }
    
    func videoQualityState() -> (current: Int, preferred: UniversalVideoContentVideoQuality, available: [Int])? {
        return nil
    }
    
    func videoQualityStateSignal() -> Signal<(current: Int, preferred: UniversalVideoContentVideoQuality, available: [Int])?, NoError> {
        return .single(nil)
    }
    
    func addPlaybackCompleted(_ f: @escaping () -> Void) -> Int {
        return self.playbackCompletedListeners.add(f)
    }
    
    func removePlaybackCompleted(_ index: Int) {
        self.playbackCompletedListeners.remove(index)
    }
    
    func fetchControl(_ control: UniversalVideoNodeFetchControl) {
    }
    
    func notifyPlaybackControlsHidden(_ hidden: Bool) {   
    }

    func setCanPlaybackWithoutHierarchy(_ canPlaybackWithoutHierarchy: Bool) {
    }
    
    func enterNativePictureInPicture() -> Bool {
        return false
    }
    
    func exitNativePictureInPicture() {
    }
    
    func setNativePictureInPictureIsActive(_ value: Bool) {
    }
}

