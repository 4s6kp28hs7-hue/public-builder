import SwiftUI

// MARK: - Barra del tempo
// Da 1000 pt (iPad Air in orizzontale: 1180) c'è tutto. Sotto i 1000 la velocità diventa un solo pulsante che gira tra i
// valori; sotto i 700 spariscono giri ed eventi, sotto i 440 anche i salti di 10 s: restano da tastiera e dal menu.

struct ReplayBar: View {
    @ObservedObject var window: WindowState
    @ObservedObject var replay: ReplayModel
    @Environment(\.scenePhase) private var scene

    var body: some View {
        VStack(spacing: 0) {
            if replay.phase == .idle {
                Color.clear.frame(height: 0)
            } else {
                HLine()
                content.frame(height: 34).background(Theme.header)
            }
        }
        .onAppear { replay.attach(window.vm) }
        .onChange(of: scene) { _, now in if now == .background { replay.pause() } }
    }

    @ViewBuilder
    private var content: some View {
        switch replay.phase {
        case .active: GeometryReader { g in ReplayControls(vm: window.vm, replay: replay, width: g.size.width) }
        case .failed(let e): ReplayBarNote(replay: replay, text: e, busy: false)
        default: ReplayBarNote(replay: replay, text: replay.isLive ? "Connecting to the live session…" : "Preparing the replay…", busy: true)
        }
    }
}

private struct ReplayBarNote: View {
    let replay: ReplayModel
    let text: String
    let busy: Bool

    var body: some View {
        HStack(spacing: 8) {
            if busy { ProgressView().controlSize(.mini) }
            Text(text).foregroundStyle(busy ? Color.secondary : ReplayTint.orange).lineLimit(2)
            if replay.needsAccount { AccountButton() }
            if !busy {
                Button("Retry") { replay.open() }.buttonStyle(BarButtonStyle(on: true)).accessibilityIdentifier("replay.retry")
            }
            Button(busy ? "Cancel" : "Close") { replay.close() }.buttonStyle(BarButtonStyle()).accessibilityIdentifier("replay.dismiss")
            Spacer(minLength: 0)
        }
        .font(Theme.small)
        .padding(.horizontal, 8)
        .frame(maxHeight: .infinity)
    }
}

private struct ReplayControls: View {
    let vm: ViewModel
    @ObservedObject var replay: ReplayModel
    let width: CGFloat

    var body: some View {
        HStack(spacing: 1) {
            transport
            VLine().frame(height: 18).padding(.horizontal, 3)
            rates
            if let l = replay.live { LiveChip(replay: replay, live: l).padding(.leading, 4) }
            ReplayClockText(replay: replay, clock: replay.clock, lap: replay.state.lap, total: replay.totalLaps)
                .padding(.horizontal, 6)
            ReplayTimeline(vm: vm, replay: replay).padding(.horizontal, 4)
            tail
        }
        .padding(.horizontal, 4)
        .frame(width: width, height: 34)
    }

    @ViewBuilder
    private var transport: some View {
        if width >= 700 {
            ReplayButton(icon: "arrow.left.to.line", title: "Previous event", id: "replay.event.previous") { replay.previousEvent() }
            ReplayButton(icon: "backward.end.fill", title: "Previous lap", id: "replay.lap.previous") { replay.previousLap() }
        }
        if width >= 440 {
            ReplayButton(icon: "gobackward.10", title: "Back 10 seconds", id: "replay.back") { replay.step(-10) }
        }
        ReplayButton(icon: replay.clock.playing ? "pause.fill" : "play.fill", title: replay.clock.playing ? "Pause" : "Play",
                     id: "replay.play") { replay.togglePlay() }
        if width >= 440 {
            ReplayButton(icon: "goforward.10", title: "Forward 10 seconds", id: "replay.forward") { replay.step(10) }
        }
        if width >= 700 {
            ReplayButton(icon: "forward.end.fill", title: "Next lap", id: "replay.lap.next") { replay.nextLap() }
            ReplayButton(icon: "arrow.right.to.line", title: "Next event", id: "replay.event.next") { replay.nextEvent() }
        }
    }

    @ViewBuilder
    private var rates: some View {
        if width >= 1000 {
            ForEach(ReplayClock.rates, id: \.self) { r in
                Button(ReplayText.rate(r)) { replay.setRate(r) }
                    .buttonStyle(BarButtonStyle(on: replay.clock.rate == r))
                    .accessibilityLabel("Speed \(ReplayText.rate(r))")
                    .accessibilityIdentifier("replay.rate.\(ReplayText.rate(r))")
            }
        } else {
            Button(ReplayText.rate(replay.clock.rate)) { replay.cycleRate() }
                .buttonStyle(BarButtonStyle())
                .help("Speed: click for the next one")
                .accessibilityLabel("Speed \(ReplayText.rate(replay.clock.rate)), switch to the next one")
                .accessibilityIdentifier("replay.rate")
        }
    }

    @ViewBuilder
    private var tail: some View {
        if !replay.missing.isEmpty {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 10)).foregroundStyle(ReplayTint.orange)
                .frame(width: 20, height: 22)
                .contentShape(Rectangle())
                .help("Not downloaded: " + replay.missing.joined(separator: ", ") + ". Close and reopen the replay to try again.")
                .accessibilityLabel("Data not downloaded: " + replay.missing.joined(separator: ", "))
        }
        ReplayButton(icon: replay.spoilerGuard ? "eye.slash" : "eye",
                     title: replay.spoilerGuard ? "Spoiler block on: the future is hidden" : "Spoiler block off",
                     id: "replay.spoiler", on: replay.spoilerGuard) { replay.setSpoilerGuard(!replay.spoilerGuard) }
        ReplayButton(icon: "xmark", title: "Close replay", id: "replay.close") { replay.close() }
    }
}

private struct ReplayButton: View {
    let icon: String
    let title: String
    let id: String
    var on = false
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 11)) }
            .buttonStyle(BarButtonStyle(on: on))
            .help(title)
            .accessibilityLabel(title)
            .accessibilityIdentifier(id)
    }
}

/// Ora e giro: si aggiorna da solo, senza toccare il resto della barra.
private struct ReplayClockText: View {
    let replay: ReplayModel
    let clock: ReplayClock
    let lap: Int?
    let total: Int?

    var body: some View {
        HStack(spacing: 6) {
            TimelineView(.animation(minimumInterval: 0.2, paused: !clock.playing)) { tl in
                Text(ReplayText.time(clock.now(tl.date.timeIntervalSince1970)))
            }
            if let lap { Text("L\(lap)" + (total.map { "/\($0)" } ?? "")).fontWeight(.semibold) }
        }
        .font(Theme.small.monospacedDigit())
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("replay.time")
    }
}

// MARK: - Linea del tempo

private struct ReplayTimeline: View {
    @ObservedObject var vm: ViewModel
    @ObservedObject var replay: ReplayModel
    @GestureState private var drag: Double?         // torna nil anche se il sistema annulla il gesto
    @State private var hover: CGFloat?

    static let height: CGFloat = 26

    var body: some View {
        GeometryReader { g in
            let picked = Set(vm.selected.map { $0.driver_number })
            let scale = TimeScale(range: replay.range, width: max(g.size.width, 1))
            ZStack(alignment: .topLeading) {
                TimelineMarks(markers: replay.log?.markers ?? [], scale: scale, version: replay.range, picked: picked).equatable()
                TimelineCursor(clock: replay.clock, drag: drag, scale: scale, hides: replay.spoilerGuard)
            }
            .contentShape(Rectangle())
            .gesture(dragging(scale))
            .onContinuousHover { phase in
                if case .active(let p) = phase { hover = p.x } else { hover = nil }
            }
            .overlay(alignment: .topLeading) { label(scale) }
        }
        .frame(height: Self.height)
        .accessibilityElement()
        .accessibilityLabel("Timeline")
        .accessibilityValue(ReplayText.time(replay.now))
        .accessibilityAdjustableAction { d in replay.step(d == .increment ? 10 : -10) }
        .accessibilityIdentifier("replay.timeline")
    }

    private func dragging(_ s: TimeScale) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($drag) { v, state, _ in state = s.time(v.location.x) }
            .onChanged { v in replay.scrub(to: s.time(v.location.x)) }
            .onEnded { v in replay.endScrub(at: s.time(v.location.x)) }
    }

    @ViewBuilder
    private func label(_ s: TimeScale) -> some View {
        if let x = drag.map({ s.x($0) }) ?? hover {
            let right = x > s.width / 2
            TimelineLabel(text: text(at: s.time(x), s))
                .frame(width: s.width, alignment: right ? .trailing : .leading)
                .offset(x: right ? x - s.width : x, y: -24)
                .allowsHitTesting(false)
        }
    }

    /// Con il blocco spoiler il futuro dice soltanto l'ora.
    private func text(at t: Double, _ s: TimeScale) -> String {
        var p = [ReplayText.time(t)]
        if replay.spoilerGuard && t > replay.now { return p[0] }
        if let l = replay.lap(at: t) { p.append("L\(l)") }
        if let m = marker(near: t, s) {
            p.append(words(m))
        }
        return p.joined(separator: " · ")
    }

    private func words(_ m: TimelineMarker) -> String {
        // Il testo di una sosta o di una bandiera ancora in corso direbbe già come finisce
        let open = replay.spoilerGuard && m.to > replay.now
        guard let d = m.driver else { return open && m.kind == .yellow ? "Yellow flag" : m.text }
        if open && m.kind == .pit { return "\(replay.label(d)) · in the pits" }
        let who = replay.label(d)
        if m.kind == .overtake, let i = replay.items.first(where: { $0.kind == .overtake && $0.time == m.from && $0.driver == d }) {
            return "\(who) \(i.text)"              // con le sigle, non i numeri
        }
        return m.text.contains(who) ? m.text : "\(who) · \(m.text)"
    }

    private func marker(near t: Double, _ s: TimeScale) -> TimelineMarker? {
        let limit = replay.spoilerGuard ? replay.now : .infinity
        let reach = 4 * s.perPoint
        let picked = Set(vm.selected.map { $0.driver_number })
        let near = (replay.log?.markers ?? []).filter { m in
            m.from <= limit && m.from - reach <= t && t <= m.to + reach && TimelineMarks.shows(m, picked)
        }
        return near.min { rank($0.kind) < rank($1.kind) }
    }

    private func rank(_ k: TimelineMarker.Kind) -> Int {
        switch k {
        case .red: return 0
        case .safetyCar, .virtualSafetyCar: return 1
        case .start, .finish: return 2
        case .yellow, .penalty: return 3
        case .pit: return 4
        case .overtake: return 5
        case .radio: return 6
        }
    }
}

struct TimeScale: Equatable {
    let range: ClosedRange<Double>
    let width: CGFloat

    var perPoint: Double { (range.upperBound - range.lowerBound) / Double(width) }
    func x(_ t: Double) -> CGFloat { CGFloat((t - range.lowerBound) / perPoint) }
    func time(_ x: CGFloat) -> Double { range.lowerBound + Double(min(max(x, 0), width)) * perPoint }
}

private struct TimelineLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.small.monospacedDigit())
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(height: 20)
            .background(Theme.header, in: RoundedRectangle(cornerRadius: Theme.soft))
            .overlay(RoundedRectangle(cornerRadius: Theme.soft).strokeBorder(Theme.line))
    }
}

/// I segni, tutti: quelli nel futuro li copre `TimelineCursor`. Si ridisegna solo se cambia la larghezza o la selezione.
/// I sorpassi sono centinaia: solo quelli dei piloti selezionati.
/// Tre file, così non conta solo il colore: bandiere sopra, soste in mezzo, sorpassi sotto.
private struct TimelineMarks: View, Equatable {
    let markers: [TimelineMarker]
    let scale: TimeScale
    let version: ClosedRange<Double>
    let picked: Set<Int>

    static func shows(_ m: TimelineMarker, _ picked: Set<Int>) -> Bool {
        switch m.kind {
        case .radio: return false
        case .overtake: return m.driver.map { picked.contains($0) } ?? false
        default: return true
        }
    }

    static func == (a: TimelineMarks, b: TimelineMarks) -> Bool {
        a.scale == b.scale && a.version == b.version && a.markers == b.markers && a.picked == b.picked
    }

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.plot))
            for m in markers where Self.shows(m, picked) { draw(ctx, m) }
        }
    }

    private func draw(_ ctx: GraphicsContext, _ m: TimelineMarker) {
        let x = scale.x(m.from)
        let w = max(scale.x(m.to) - x, 1.5)
        let r: CGRect
        switch m.kind {
        case .radio: return
        case .pit: r = CGRect(x: x, y: 13, width: 1.5, height: 6)
        case .overtake: r = CGRect(x: x, y: 20, width: 1.5, height: 5)
        case .start, .finish: r = CGRect(x: x, y: 1, width: 2, height: 24)
        default: r = CGRect(x: x, y: 2, width: w, height: 8)
        }
        ctx.fill(Path(r), with: .color(ReplayTint.marker(m.kind)))
    }
}

private struct TimelineCursor: View {
    let clock: ReplayClock
    let drag: Double?
    let scale: TimeScale
    let hides: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.1, paused: !clock.playing || drag != nil)) { tl in
            let now = clock.now(tl.date.timeIntervalSince1970)
            Canvas { ctx, size in draw(ctx, size, now) }
        }
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ now: Double) {
        let x = scale.x(now)
        let future = CGRect(x: x, y: 0, width: max(size.width - x, 0), height: size.height)
        ctx.fill(Path(future), with: .color(hides ? Theme.window : Theme.window.opacity(0.55)))
        ctx.fill(Path(CGRect(x: 0, y: size.height - 1, width: x, height: 1)), with: .color(Theme.accent))
        line(ctx, x, size, .white)
        if let drag { line(ctx, scale.x(drag), size, Theme.accent) }
    }

    private func line(_ ctx: GraphicsContext, _ x: CGFloat, _ size: CGSize, _ c: Color) {
        ctx.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: size.height)), with: .color(c))
    }
}
