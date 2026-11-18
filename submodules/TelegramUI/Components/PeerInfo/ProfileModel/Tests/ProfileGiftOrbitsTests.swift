import XCTest
import CoreGraphics
@testable import ProfileModel

/// Which gifts orbit the avatar and when (slice 8a, P §0, §1.1, §4.1; F §2.8; `GiftsLayer.swift:128-187`).
final class ProfileGiftOrbitsTests: XCTestCase {
    private func candidate(_ id: String, pinned: Bool = true, unique: Int64? = 1) -> ProfileOrbitGiftCandidate {
        return ProfileOrbitGiftCandidate(id: id, isPinned: pinned, uniqueId: unique)
    }

    /// Pinned collectibles only, minus the worn one, in pin order, at most the pin limit.
    func test_orbitGifts_filter() {
        let candidates = [
            self.candidate("a", unique: 1),
            self.candidate("b", pinned: false, unique: 2),
            self.candidate("c", unique: nil),
            self.candidate("d", unique: 4),
            self.candidate("e", unique: 5)
        ]
        XCTAssertEqual(profileOrbitGifts(candidates, wornGiftId: 4, limit: 6), ["a", "e"])
        XCTAssertEqual(profileOrbitGifts(candidates, wornGiftId: nil, limit: 6), ["a", "d", "e"])
        let many = (0 ..< 8).map { self.candidate("g\($0)", unique: Int64($0 + 10)) }
        XCTAssertEqual(profileOrbitGifts(many, wornGiftId: nil, limit: 6), ["g0", "g1", "g2", "g3", "g4", "g5"])
    }

    /// No room, no gifts (8a review minor).
    func test_orbitGifts_zeroLimit() {
        XCTAssertEqual(profileOrbitGifts([self.candidate("a")], wornGiftId: nil, limit: 0), [])
    }

    /// The worn gift leaves the orbits whoever wears it: a channel too (P §5 #6).
    func test_orbitGifts_channelWornExcluded() {
        let candidates = [self.candidate("x", unique: 7), self.candidate("y", unique: 8)]
        XCTAssertEqual(profileOrbitGifts(candidates, wornGiftId: 8, limit: 6), ["x"])
    }

    /// Users, secret chats, My Profile and channels have gifts on orbits; bots, groups and Saved Messages none (P §0).
    func test_showsGiftOrbits_kinds() {
        XCTAssertTrue(profileShowsGiftOrbits(kind: .user))
        XCTAssertTrue(profileShowsGiftOrbits(kind: .secretChat))
        XCTAssertTrue(profileShowsGiftOrbits(kind: .myProfile))
        XCTAssertTrue(profileShowsGiftOrbits(kind: .channel))
        XCTAssertFalse(profileShowsGiftOrbits(kind: .bot))
        XCTAssertFalse(profileShowsGiftOrbits(kind: .group))
        XCTAssertFalse(profileShowsGiftOrbits(kind: .savedMessages))
    }

    private func gates(editing: Bool = false, searching: Bool = false, selecting: Bool = false, expand: CGFloat = 0.0, rising: Bool = true, suction: CGFloat = 0.0, scroll: CGFloat = 0.0) -> ProfileGiftOrbitsGates {
        return profileGiftOrbitsGates(isEditing: editing, isSearching: searching, isSelecting: selecting, expand: expand, expandIsRising: rising, suction: suction, scroll: scroll)
    }

    /// The drops leave early as the photo opens and come back late as it closes (`GiftsLayer.swift:128-131`).
    func test_gates_scatterAsymmetric() {
        // smooth(ramp(0.2, 0.02, 0.25)) and smooth(ramp(0.2, 0.05, 0.6)).
        XCTAssertEqual(self.gates(expand: 0.2, rising: true).scatterTarget, 0.8788, accuracy: 1e-3)
        XCTAssertEqual(self.gates(expand: 0.2, rising: false).scatterTarget, 0.1826, accuracy: 1e-3)
        XCTAssertEqual(self.gates(expand: 0.0).scatterTarget, 0.0)
        XCTAssertEqual(self.gates(expand: 1.0, rising: false).scatterTarget, 1.0)
    }

    /// The drops are drawn in behind the avatar by 0.7 of its suction, and gone at 0.72 of the suction's scroll
    /// (`ProfileScroll.swift:110-115`).
    func test_gates_suckAndGone() {
        XCTAssertEqual(self.gates(suction: 0.35).suck, 0.5, accuracy: 1e-6)
        XCTAssertEqual(self.gates(suction: 0.7).suck, 1.0, accuracy: 1e-6)
        let goneScroll = ProfileCollapseMetrics.suctionStart + 0.72 * (ProfileCollapseMetrics.suctionEnd - ProfileCollapseMetrics.suctionStart)
        XCTAssertTrue(self.gates(scroll: goneScroll).isGone)
        XCTAssertFalse(self.gates(scroll: goneScroll - 1.0).isGone)
        XCTAssertTrue(self.gates(expand: 1.0).isGone)
    }

    /// Edit mode, search and selection hide the drops and take their touches (today's hides the cover); so do the photo
    /// opening and the suction.
    func test_gates_editHidesAndBlocks() {
        XCTAssertEqual(self.gates().shown, 1.0)
        XCTAssertTrue(self.gates().isInteractive)
        for gates in [self.gates(editing: true), self.gates(searching: true), self.gates(selecting: true)] {
            XCTAssertEqual(gates.shown, 0.0)
            XCTAssertFalse(gates.isInteractive)
        }
        XCTAssertFalse(self.gates(expand: 0.05).isInteractive)
        XCTAssertFalse(self.gates(suction: 0.1).isInteractive)
    }

    // MARK: The lens (slice 8d, the demo's `glassBack`, `Blob.metal:312-375`)

    /// The demo's curve (`Blob.metal:334`) at the lens's strength (the user, 2026-11-13: "significantly increase refraction
    /// strength"): the rim's pull 3.5 times the demo's, the middle's magnification 0.7 at most (it never turns the middle
    /// upside down).
    func test_lensProfile_demoCurveAtTheStrength() {
        XCTAssertEqual(profileGiftLensStrength, 3.5, accuracy: 1e-9)
        XCTAssertEqual(profileGiftLensProfile(rho: 0.0), 0.3, accuracy: 1e-9)
        XCTAssertEqual(profileGiftLensProfile(rho: 1.0), 1.0 + 0.42 * 3.5, accuracy: 1e-9)
        XCTAssertGreaterThan(profileGiftLensProfile(rho: 0.0), 0.0)
        var last = profileGiftLensProfile(rho: 0.0)
        for i in 1 ... 20 {
            let value = profileGiftLensProfile(rho: Double(i) / 20.0)
            XCTAssertGreaterThan(value, last)
            last = value
        }
    }

    /// The displacement filter's amount bounds the largest shift (the rim's, plus the sway's 0.02 r), so the map never
    /// saturates.
    func test_lensAmount_boundsTheShift() {
        for radius: CGFloat in [8.0, 20.0, 34.0] {
            var largest: CGFloat = 0.0
            for i in 0 ... 50 {
                let rho = Double(i) / 50.0
                let shift = CGFloat(rho) * radius * CGFloat(profileGiftLensProfile(rho: rho) - 1.0)
                largest = max(largest, abs(shift) + 0.02 * radius)
            }
            XCTAssertLessThan(largest, profileGiftLensAmount(radius: radius))
            XCTAssertLessThan(profileGiftLensAmount(radius: radius), largest * 1.2)
        }
    }

    /// The lens's capture keeps its size while the drop moves and breathes (8d review I1: a new surface every frame): its
    /// side steps in 32 pt and its corner sits on whole points, and it reaches the amount beyond the drop.
    func test_lensFrame_stepsItsSide_andSnapsItsCorner() {
        let amount: CGFloat = 50.0
        var sides = Set<CGFloat>()
        for i in 0 ..< 40 {
            let radius = 30.0 + CGFloat(i) * 0.02
            let center = CGPoint(x: 100.0 + CGFloat(i) * 0.37, y: 80.0 + CGFloat(i) * 0.53)
            let frame = profileGiftLensFrame(center: center, radius: radius, amount: amount)
            sides.insert(frame.width)
            XCTAssertEqual(frame.width, frame.height)
            XCTAssertEqual(frame.width.truncatingRemainder(dividingBy: 32.0), 0.0)
            XCTAssertEqual(frame.minX, frame.minX.rounded())
            XCTAssertEqual(frame.minY, frame.minY.rounded())
            XCTAssertLessThanOrEqual(frame.minX, center.x - radius - amount)
            XCTAssertGreaterThanOrEqual(frame.maxX, center.x + radius + amount)
            XCTAssertLessThanOrEqual(frame.minY, center.y - radius - amount)
            XCTAssertGreaterThanOrEqual(frame.maxY, center.y + radius + amount)
        }
        XCTAssertEqual(sides.count, 1, "one size while the drop moves and breathes")
    }

    /// The filter's amount is kept while it is within [needed, 1.3 × needed] (8d review I3: the filters re-set every
    /// frame), else set to 1.15 × needed; never below what is needed.
    func test_lensNextAmount_keptWithinItsBand() {
        let needed = profileGiftLensAmount(radius: 30.0)
        XCTAssertEqual(profileGiftLensNextAmount(radius: 30.0, current: needed * 1.2), needed * 1.2)
        XCTAssertEqual(profileGiftLensNextAmount(radius: 30.0, current: needed), needed)
        let fresh = profileGiftLensNextAmount(radius: 30.0, current: 0.0)
        XCTAssertGreaterThanOrEqual(fresh, needed * 1.15)
        XCTAssertLessThan(fresh, needed * 1.15 + 2.0)
        XCTAssertEqual(profileGiftLensNextAmount(radius: 30.0, current: needed * 0.99), fresh)
        XCTAssertEqual(profileGiftLensNextAmount(radius: 30.0, current: needed * 1.31), fresh)
        // Breathing by ±5 % around a fresh amount keeps it.
        var amount = fresh
        var changes = 0
        for i in 0 ..< 200 {
            let radius = 30.0 * (1.0 + 0.05 * sin(Double(i) * 0.1))
            let next = profileGiftLensNextAmount(radius: CGFloat(radius), current: amount)
            if next != amount {
                changes += 1
            }
            amount = next
        }
        XCTAssertEqual(changes, 0)
    }

    /// The final review: every profile of a kind that shows orbits now makes its (empty) orbits early, and their
    /// interactivity flips at the page's scroll thresholds; VoiceOver hears of a layout change only with gifts shown.
    func test_onlyGiftsPostALayoutChange() {
        XCTAssertFalse(profileGiftOrbitsPostsLayoutChange(hasGifts: false, wasInteractive: false, isInteractive: true))
        XCTAssertTrue(profileGiftOrbitsPostsLayoutChange(hasGifts: true, wasInteractive: false, isInteractive: true))
        XCTAssertFalse(profileGiftOrbitsPostsLayoutChange(hasGifts: true, wasInteractive: true, isInteractive: true))
    }
}
