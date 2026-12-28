import SwiftUI

// MARK: - Telemetria del momento
// Una striscia per pilota selezionato: velocità, gas e freno degli ultimi secondi, marcia e velocità di adesso.

struct CarPane: View {
    @ObservedObject var window: WindowState
    @ObservedObject var replay: ReplayModel

    var body: some View {
        ReplayGate(window: window, replay: replay, id: "cars",
                   text: "Speed, throttle, brake and gear of the selected drivers, moment by moment.") {
            CarStrips(vm: window.vm, replay: replay, cars: replay.cars)
        }
        .onAppear { replay.cars.appeared() }
        .onDisappear { replay.cars.disappeared() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("cars")
    }
}

private struct CarStrips: View {
    @ObservedObject var vm: ViewModel
    @ObservedObject var replay: ReplayModel
    @ObservedObject var cars: CarFeed

    var body: some View {
        let drivers = replay.carDrivers
        VStack(spacing: 0) {
            legend
            HLine()
            if drivers.isEmpty {
                Text("Click a driver to see their car.").font(Theme.body).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if replay.clock.rate > CarFeed.maxRate {
                Text("Up to 10× only: faster than that, the data cannot keep up.").font(Theme.body).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ForEach(drivers, id: \.self) { d in
                    CarStrip(clock: replay.clock, cars: cars, driver: d, label: replay.label(d), color: replay.tint(d, vm), waiting: cars.waiting.contains(d))
                    HLine()
                }
            }
        }
    }

    private var legend: some View {
        HStack(spacing: 10) {
            Text("Last \(Int(CarStrip.span)) s").foregroundStyle(.secondary)
            Text("speed 0-360 km/h").foregroundStyle(.secondary)
            Text("throttle").foregroundStyle(ReplayTint.green)
            Text("brake").foregroundStyle(ReplayTint.red)
            Spacer(minLength: 0)
            if let p = cars.problem { Text(p).foregroundStyle(ReplayTint.orange).lineLimit(1) }
        }
        .font(Theme.small)
        .lineLimit(1)
        .padding(.horizontal, 6)
        .frame(height: Theme.row)
    }
}

private struct CarStrip: View {
    static let span = 40.0                          // s
    static let top = 360.0                          // km/h

    let clock: ReplayClock
    let cars: CarFeed
    let driver: Int
    let label: String
    let color: Color
    let waiting: Bool

    var body: some View {
        HStack(spacing: 6) {
            // I numeri cambiano circa 4 volte al secondo: solo il disegno scorre fluido
            TimelineView(.animation(minimumInterval: 0.2, paused: !clock.playing)) { tl in
                numbers(cars.stream.reading(driver, at: clock.now(tl.date.timeIntervalSince1970)))
            }
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !clock.playing)) { tl in
                let t = clock.now(tl.date.timeIntervalSince1970)
                Canvas { ctx, size in draw(ctx, size, t) }
            }
        }
        .overlay { if waiting { Text("Loading…").font(Theme.small).foregroundStyle(.secondary) } }
        .frame(maxWidth: .infinity, minHeight: 30, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("cars.\(label)")
    }

    private func numbers(_ s: CarMoment?) -> some View {
        HStack(spacing: 6) {
            Rectangle().fill(color).frame(width: 3)
            VStack(alignment: .leading, spacing: 0) {
                Text(label).fontWeight(.semibold)
                Text(s?.speed.map { String(format: "%.0f km/h", $0) } ?? "–").foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Text(s?.gear.map { $0 == 0 ? "N" : "\($0)" } ?? "–").font(.system(size: 17, weight: .semibold).monospacedDigit())
        }
        .font(Theme.small.monospacedDigit())
        .lineLimit(1)
        .frame(width: 96)
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ t: Double) {
        let from = t - Self.span
        let list = cars.stream.samples(driver, from: from - CarStream.maxGap, to: t)
        guard size.height > 20 else { return }
        // Sopra la velocità, sotto gas (verde, in su) e freno (rosso, a tutta altezza)
        let split = size.height * 0.68, foot = size.height - split - 3
        func x(_ v: Double) -> CGFloat { CGFloat((v - from) / Self.span) * size.width }
        for v in [100.0, 200, 300] {
            let y = split * (1 - v / Self.top)
            ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 0.5)), with: .color(.white.opacity(0.1)))
        }
        var speed = Path()
        var last: CarMoment?
        for s in list {
            if let p = last, s.time - p.time <= CarStream.maxGap {
                let w = x(s.time) - x(p.time)
                if let g = p.throttle, g > 0 {
                    ctx.fill(Path(CGRect(x: x(p.time), y: size.height - foot * g / 100, width: w + 0.5, height: foot * g / 100)), with: .color(ReplayTint.green.opacity(0.55)))
                }
                if let b = p.brake, b > 0 {
                    ctx.fill(Path(CGRect(x: x(p.time), y: size.height - foot, width: w + 0.5, height: foot)), with: .color(ReplayTint.red.opacity(0.8)))
                }
                if let a = p.speed, let b = s.speed {
                    speed.move(to: CGPoint(x: x(p.time), y: split * (1 - a / Self.top)))
                    speed.addLine(to: CGPoint(x: x(s.time), y: split * (1 - b / Self.top)))
                }
            }
            last = s
        }
        ctx.stroke(speed, with: .color(color), lineWidth: 1.5)
    }
}
