import SwiftUI

// TEMPORARY placeholders: each skin draws the Classic face until its real translation
// from the Android Compose code is written. Delete a stub when its real file is added.

struct KnobTimerFace: View {
    let ctx: TimerFaceContext
    let model: TimerDialModel
    let onPrimary: () -> Void
    let onTick: (Bool) -> Void

    var body: some View { ClassicTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick) }
}

struct HourglassTimerFace: View {
    let ctx: TimerFaceContext
    let model: TimerDialModel
    let onPrimary: () -> Void
    let onTick: (Bool) -> Void

    var body: some View { ClassicTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick) }
}

struct VinylTimerFace: View {
    let ctx: TimerFaceContext
    let model: TimerDialModel
    let onPrimary: () -> Void
    let onTick: (Bool) -> Void

    var body: some View { ClassicTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick) }
}

struct FlipClockTimerFace: View {
    let ctx: TimerFaceContext
    let model: TimerDialModel
    let onPrimary: () -> Void
    let onTick: (Bool) -> Void

    var body: some View { ClassicTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick) }
}

struct TimeDiscTimerFace: View {
    let ctx: TimerFaceContext
    let model: TimerDialModel
    let onPrimary: () -> Void
    let onTick: (Bool) -> Void

    var body: some View { ClassicTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick) }
}

struct PieTimerFace: View {
    let ctx: TimerFaceContext
    let model: TimerDialModel
    let onPrimary: () -> Void
    let onTick: (Bool) -> Void

    var body: some View { ClassicTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick) }
}

struct CompassTimerFace: View {
    let ctx: TimerFaceContext
    let model: TimerDialModel
    let onPrimary: () -> Void
    let onTick: (Bool) -> Void

    var body: some View { ClassicTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick) }
}

struct PixelAlarmTimerFace: View {
    let ctx: TimerFaceContext
    let model: TimerDialModel
    let onPrimary: () -> Void
    let onTick: (Bool) -> Void

    var body: some View { ClassicTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick) }
}

struct WaterOrbTimerFace: View {
    let ctx: TimerFaceContext
    let model: TimerDialModel
    let onPrimary: () -> Void
    let onTick: (Bool) -> Void

    var body: some View { ClassicTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick) }
}

struct PixelSportTimerFace: View {
    let ctx: TimerFaceContext
    let model: TimerDialModel
    let onPrimary: () -> Void
    let onTick: (Bool) -> Void

    var body: some View { ClassicTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick) }
}

struct LcdAlarmTimerFace: View {
    let ctx: TimerFaceContext
    let model: TimerDialModel
    let onPrimary: () -> Void
    let onTick: (Bool) -> Void

    var body: some View { ClassicTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick) }
}

struct PixelToiletTimerFace: View {
    let ctx: TimerFaceContext
    let model: TimerDialModel
    let onPrimary: () -> Void
    let onTick: (Bool) -> Void

    var body: some View { ClassicTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick) }
}

struct GaugeTimerFace: View {
    let variant: TimerDialStyle
    let ctx: TimerFaceContext
    let model: TimerDialModel
    let onPrimary: () -> Void
    let onTick: (Bool) -> Void

    var body: some View { ClassicTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick) }
}
