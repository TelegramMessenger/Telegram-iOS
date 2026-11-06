import Foundation

// The controller's lab numbers (medians over the 10 join phases; streams with the 0.2 s player the stream path needs),
// as `testBaselineTable` printed them on 2026-11-02, after the final review's fixes; the stream rows again on 2026-11-03,
// with the real ladder (medium and full: the server refuses thumbnail) and the stream resume buffer at 2000. No later change may make any cell worse
// (`testNoCellIsWorseThanTheLabBaseline`, with the gate's tolerances).
enum BroadcastLabBaseline {
    static let cells: [String: [String: Double]] = [
        "audio-wifi-none": ["audio.startMs": 30.0, "audio.stallCount": 0.0, "audio.stallMs": 0.0, "audio.latencyMedianMs": 3024.0],
        "audio-wifi-events": ["audio.startMs": 30.0, "audio.stallCount": 0.0, "audio.stallMs": 0.0, "audio.latencyMedianMs": 3024.0],
        "audio-lte-none": ["audio.startMs": 80.0, "audio.stallCount": 0.0, "audio.stallMs": 0.0, "audio.latencyMedianMs": 3080.0],
        "audio-lte-events": ["audio.startMs": 80.0, "audio.stallCount": 0.0, "audio.stallMs": 0.0, "audio.latencyMedianMs": 3080.0],
        "audio-poor-lte-none": ["audio.startMs": 220.0, "audio.stallCount": 0.0, "audio.stallMs": 0.0, "audio.latencyMedianMs": 3216.0],
        "audio-poor-lte-events": ["audio.startMs": 220.0, "audio.stallCount": 1.0, "audio.stallMs": 140.0, "audio.latencyMedianMs": 3343.0],
        "audio-3g-none": ["audio.startMs": 440.0, "audio.stallCount": 0.0, "audio.stallMs": 0.0, "audio.latencyMedianMs": 3432.0],
        "audio-3g-events": ["audio.startMs": 440.0, "audio.stallCount": 0.5, "audio.stallMs": 100.0, "audio.latencyMedianMs": 3500.0],
        "audio-step-down-none": ["audio.startMs": 100.0, "audio.stallCount": 0.0, "audio.stallMs": 0.0, "audio.latencyMedianMs": 3100.0],
        "audio-step-down-events": ["audio.startMs": 100.0, "audio.stallCount": 0.0, "audio.stallMs": 0.0, "audio.latencyMedianMs": 3100.0],
        "tiles-wifi-none": ["audio.startMs": 30.0, "audio.stallCount": 0.0, "audio.stallMs": 0.0, "audio.latencyMedianMs": 3024.0],
        "tiles-wifi-events": ["audio.startMs": 30.0, "audio.stallCount": 0.5, "audio.stallMs": 20.0, "audio.latencyMedianMs": 3044.5],
        "tiles-lte-none": ["audio.startMs": 80.0, "audio.stallCount": 0.0, "audio.stallMs": 0.0, "audio.latencyMedianMs": 3080.0],
        "tiles-lte-events": ["audio.startMs": 80.0, "audio.stallCount": 1.0, "audio.stallMs": 375.0, "audio.latencyMedianMs": 3451.0],
        "tiles-poor-lte-none": ["audio.startMs": 220.0, "audio.stallCount": 0.0, "audio.stallMs": 0.0, "audio.latencyMedianMs": 3216.0],
        "tiles-poor-lte-events": ["audio.startMs": 220.0, "audio.stallCount": 1.0, "audio.stallMs": 825.0, "audio.latencyMedianMs": 4025.5],
        "tiles-3g-none": ["audio.startMs": 440.0, "audio.stallCount": 0.0, "audio.stallMs": 0.0, "audio.latencyMedianMs": 3432.0],
        "tiles-3g-events": ["audio.startMs": 440.0, "audio.stallCount": 1.0, "audio.stallMs": 675.0, "audio.latencyMedianMs": 4073.5],
        "tiles-step-down-none": ["audio.startMs": 100.0, "audio.stallCount": 1.0, "audio.stallMs": 4130.0, "audio.latencyMedianMs": 7226.5],
        "tiles-step-down-events": ["audio.startMs": 100.0, "audio.stallCount": 2.0, "audio.stallMs": 4580.0, "audio.latencyMedianMs": 7671.5],
        "unified-wifi-none": ["audio.startMs": 90.0, "audio.stallCount": 0.0, "audio.stallMs": 0.0, "audio.latencyMedianMs": 3830.0],
        "unified-wifi-events": ["audio.startMs": 90.0, "audio.stallCount": 1.0, "audio.stallMs": 240.0, "audio.latencyMedianMs": 4065.0],
        "unified-lte-none": ["audio.startMs": 375.0, "audio.stallCount": 0.0, "audio.stallMs": 0.0, "audio.latencyMedianMs": 4110.0],
        "unified-lte-events": ["audio.startMs": 375.0, "audio.stallCount": 1.0, "audio.stallMs": 270.0, "audio.latencyMedianMs": 4380.0],
        "unified-poor-lte-none": ["audio.startMs": 1185.0, "audio.stallCount": 0.0, "audio.stallMs": 0.0, "audio.latencyMedianMs": 4900.0],
        "unified-poor-lte-events": ["audio.startMs": 1185.0, "audio.stallCount": 1.0, "audio.stallMs": 190.0, "audio.latencyMedianMs": 5090.0],
        "unified-3g-none": ["audio.startMs": 2365.0, "audio.stallCount": 0.0, "audio.stallMs": 0.0, "audio.latencyMedianMs": 6060.0],
        "unified-3g-events": ["audio.startMs": 2365.0, "audio.stallCount": 0.0, "audio.stallMs": 0.0, "audio.latencyMedianMs": 6060.0],
        "unified-step-down-none": ["audio.startMs": 395.0, "audio.stallCount": 2.0, "audio.stallMs": 3855.0, "audio.latencyMedianMs": 8025.0],
        "unified-step-down-events": ["audio.startMs": 395.0, "audio.stallCount": 3.0, "audio.stallMs": 3885.0, "audio.latencyMedianMs": 8060.0]
    ]
}
