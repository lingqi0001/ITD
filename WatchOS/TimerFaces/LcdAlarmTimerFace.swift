import SwiftUI

// LCD Alarm face: the Pixel Alarm device drawn smooth (Android wires both through PixelAlarmTimerDial with
// `smooth = face == LcdAlarm`): true rounded corners and soft edges instead of pixel steps.

struct LcdAlarmTimerFace: View {
    let ctx: TimerFaceContext
    let model: TimerDialModel
    let onPrimary: () -> Void
    let onTick: (Bool) -> Void

    init(ctx: TimerFaceContext, model: TimerDialModel, onPrimary: @escaping () -> Void, onTick: @escaping (Bool) -> Void) {
        self.ctx = ctx
        self.model = model
        self.onPrimary = onPrimary
        self.onTick = onTick
    }

    var body: some View {
        PixelAlarmTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick, smooth: true)
    }
}
