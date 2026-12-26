import SwiftUI
import UIKit
import Combine

// MARK: - The pet of the extensions: a small pixel animal that lives over the status bar.
// It walks, stops to sit and look around, falls asleep when you stop typing (and wakes up with a jump
// when you start again), jumps with hearts when you tap it or your code works, is sad on errors,
// and runs after the ball.

enum PetState: Equatable { case walk, sit, sleep, happy, sad, startled, chase, treat, eat }

struct PetSnapshot: Equatable {
    var x: CGFloat = 80
    var lift: CGFloat = 0          // the height of a jump
    var facingRight = true
    var frame = "sit"
    var state: PetState = .sit
    var tick = 0
    var ballX: CGFloat?
    var boneX: CGFloat?            // a treat (a bone biscuit) on the ground
}

@MainActor
final class PetBrain: ObservableObject {
    @Published private(set) var s = PetSnapshot()
    var width: CGFloat = 600
    var sleepAfter: TimeInterval = 45

    private var timer: Timer?
    private var until = Date()
    private var stateStart = Date()
    private var sleptAt = Date.distantPast
    private var speed: CGFloat = 1.3

    func start() {
        LaunchGuard.mark("pets")
        guard timer == nil else { return }
        s.x = min(width - 40, 90)
        enter(.walk, for: 4)
        let t = Timer(timeInterval: 1.0 / 12.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func enter(_ st: PetState, for seconds: Double) {
        s.state = st
        stateStart = Date()
        until = Date().addingTimeInterval(seconds)
        if st == .sleep { sleptAt = Date() }
    }

    // MARK: What happens from outside

    func tapped() {
        if s.state == .sleep { enter(.startled, for: 0.7) } else { enter(.happy, for: 1.1) }
    }

    func react(_ mood: String) {
        switch mood {
        case "happy", "love": enter(.happy, for: 1.4)
        case "sad": enter(.sad, for: 3.5)
        case "sleep": enter(.sleep, for: 3600)
        case "wake": if s.state == .sleep { enter(.startled, for: 0.7) }
        case "ball": throwBall()
        case "treat": giveTreat()
        default: break
        }
    }

    func throwBall() {
        var target = CGFloat.random(in: 40...max(60, width - 40))
        if abs(target - s.x) < 80 { target = s.x > width / 2 ? 50 : width - 50 }
        s.ballX = target
        s.facingRight = target > s.x
        enter(.chase, for: 20)
    }

    // a bone biscuit falls near the pet: it goes to eat it
    func giveTreat() {
        var target = s.x + (Bool.random() ? 1 : -1) * CGFloat.random(in: 60...140)
        target = min(max(40, target), max(60, width - 40))
        s.boneX = target
        s.facingRight = target > s.x
        enter(.treat, for: 20)
    }

    // the user typed or ran something: a sleeping pet wakes up
    func activity(_ last: Date) {
        if s.state == .sleep && last > sleptAt.addingTimeInterval(0.5) { enter(.startled, for: 0.7) }
    }

    // MARK: Every frame (12 per second)

    private var frameTick = 0

    private func step() {
        let lastActivity = ExtensionHost.shared.lastActivity
        activity(lastActivity)                     // a sleeping pet may wake up
        frameTick += 1
        // asleep it barely moves: 4 redraws a second are enough (and save battery)
        if s.state == .sleep && frameTick % 3 != 0 { return }
        var n = s
        n.tick = frameTick
        let now = Date()
        let progress = CGFloat(now.timeIntervalSince(stateStart) / max(0.01, until.timeIntervalSince(stateStart)))

        switch n.state {
        case .walk:
            n.lift = 0
            let dir: CGFloat = n.facingRight ? 1 : -1
            n.x += dir * speed
            if n.x > width - 30 { n.x = width - 30; n.facingRight = false }
            if n.x < 30 { n.x = 30; n.facingRight = true }
            n.frame = (n.tick / 3) % 2 == 0 ? "walk0" : "walk1"
            if now > until {
                s = n
                enter(.sit, for: Double.random(in: 2.5...6))
                return
            }
        case .sit:
            n.lift = 0
            // blinks, and wags the tail now and then
            let k = n.tick % 40
            n.frame = k < 2 ? "blink" : ((n.tick / 5) % 6 == 0 ? "sit1" : "sit")
            if now.timeIntervalSince(lastActivity) > sleepAfter {
                s = n
                enter(.sleep, for: 3600)
                return
            }
            if now > until {
                n.facingRight = Bool.random()
                speed = CGFloat.random(in: 1.0...1.8)
                s = n
                enter(.walk, for: Double.random(in: 3...8))
                return
            }
        case .sleep:
            n.lift = 0
            n.frame = "sleep"
        case .happy:
            n.frame = "happy"
            let p1: CGFloat = min(1, progress)
            n.lift = abs(sin(p1 * CGFloat.pi * 2)) * 16
            if now > until { s = n; enter(.sit, for: 2); return }
        case .sad:
            n.lift = 0
            n.frame = "blink"
            if now > until { s = n; enter(.sit, for: 2); return }
        case .startled:
            n.frame = "happy"
            let p2: CGFloat = min(1, progress)
            n.lift = sin(p2 * CGFloat.pi) * 22
            if now > until { s = n; enter(.sit, for: 2); return }
        case .treat:
            n.lift = 0
            guard let b = n.boneX else { s = n; enter(.sit, for: 2); return }
            n.facingRight = b > n.x
            n.x += (n.facingRight ? 1 : -1) * 3
            n.frame = (n.tick / 2) % 2 == 0 ? "walk0" : "walk1"
            if abs(n.x - b) < 14 {
                s = n
                enter(.eat, for: 1.6)
                return
            }
        case .eat:
            // munching: little hops, the biscuit gets smaller, then it's happy
            n.lift = (n.tick % 4 < 2) ? 2 : 0
            n.frame = (n.tick / 3) % 2 == 0 ? "happy" : "sit"
            if now > until {
                n.boneX = nil
                s = n
                enter(.happy, for: 1.6)
                return
            }
        case .chase:
            n.lift = 0
            guard let b = n.ballX else { s = n; enter(.sit, for: 2); return }
            n.facingRight = b > n.x
            let runDir: CGFloat = n.facingRight ? 1 : -1
            n.x += runDir * 4
            n.frame = (n.tick / 2) % 2 == 0 ? "walk0" : "walk1"
            if abs(n.x - b) < 5 {
                n.ballX = nil
                s = n
                enter(.happy, for: 1.4)
                return
            }
        }
        if n != s { s = n }
    }
}

// MARK: - Drawing

// a "z" floating up while the pet sleeps (phase 0…1)
struct ZzzMark: View {
    let phase: CGFloat
    let right: Bool
    var body: some View {
        let size: CGFloat = 9 + phase * 6
        let side: CGFloat = right ? 14 : -14
        let x: CGFloat = side + phase * 10
        let y: CGFloat = -26 - phase * 18
        let fade: Double = Double(1 - phase)
        return Text("z")
            .font(.system(size: size, weight: .bold, design: .rounded))
            .foregroundStyle(Color(hex: 0x9CDCFE).opacity(fade))
            .offset(x: x, y: y)
    }
}

// a heart going up when the pet is happy
struct HeartMark: View {
    let phase: CGFloat
    let index: Int
    var body: some View {
        let x: CGFloat = CGFloat(index * 16 - 8)
        let y: CGFloat = -30 - phase * 16
        let fade: Double = Double(1 - phase)
        return Text("♥")
            .font(.system(size: 11))
            .foregroundStyle(Color(hex: 0xF14C4C).opacity(fade))
            .offset(x: x, y: y)
    }
}

struct PixelPet: View {
    let species: PetSpecies
    let frame: String
    let facingRight: Bool
    var scale: CGFloat = 2

    // one Path per color, made once for every frame (then 12 redraws a second only fill a few shapes)
    private static var cache: [String: [(Color, Path)]] = [:]

    private func shapes() -> [(Color, Path)] {
        let key = "\(species.id)#\(frame)#\(facingRight)#\(scale)"
        if let c = PixelPet.cache[key] { return c }
        let grid = species.frames[frame] ?? species.frames["sit"] ?? []
        let w = grid.first?.count ?? 30
        var paths: [Character: Path] = [:]
        for (y, row) in grid.enumerated() {
            for (x, ch) in row.enumerated() where ch != "." {
                let px = facingRight ? x : w - 1 - x
                let r = CGRect(x: CGFloat(px) * scale, y: CGFloat(y) * scale, width: scale + 0.3, height: scale + 0.3)
                paths[ch, default: Path()].addRect(r)
            }
        }
        var out: [(Color, Path)] = []
        for (ch, p) in paths {
            if let c = species.palette[ch] { out.append((Color(hex: c), p)) }
        }
        PixelPet.cache[key] = out
        return out
    }

    var body: some View {
        let grid = species.frames[frame] ?? species.frames["sit"] ?? []
        let w = grid.first?.count ?? 30
        let h = grid.count
        let list = shapes()
        Canvas { ctx, _ in
            for (color, path) in list { ctx.fill(path, with: .color(color)) }
        }
        .frame(width: CGFloat(w) * scale, height: CGFloat(h) * scale)
    }
}

// MARK: - Is Claude connected?

// Claude's pet exists only with Claude: its app connected through the connector, or an API key in the chats.
// Without Claude the pet is the dog and "claude" isn't in the list. The choice stays saved: when Claude comes
// back, so does its pet. A connection that drops for a moment (network, app in the background) isn't a goodbye.
@MainActor
final class ClaudePresence: ObservableObject {
    static let shared = ClaudePresence()
    @Published private(set) var on: Bool
    private var bag = Set<AnyCancellable>()
    private var leaving: DispatchWorkItem?
    private static let grace: TimeInterval = 20

    private static var hasKey: Bool { ChatLibrary.shared.isReady(.claude) }
    private static var connectorOn: Bool { BridgeClient.shared.enabled && AIHub.shared.selected == .claude }
    private static var connected: Bool { hasKey || (connectorOn && BridgeClient.shared.status == .connected) }

    private init() {
        // at launch the connector is still connecting: it counts, for the time of the grace
        on = ClaudePresence.hasKey || ClaudePresence.connectorOn
        watch(BridgeClient.shared.$status)
        watch(BridgeClient.shared.$enabled)
        watch(AIHub.shared.$selected)
        watch(ChatLibrary.shared.$keyed)
        watch(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification))
        watch(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification))
    }

    private func watch<P: Publisher>(_ p: P) where P.Failure == Never {
        // on the next turn: @Published speaks before the value changes
        p.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.update() } }
            .store(in: &bag)
    }

    private func update() {
        if ClaudePresence.connected {
            stay()
            if !on { on = true }
        } else if !ClaudePresence.connectorOn {
            stay()
            if on { on = false }            // turned off, or another AI is connected: at once
        } else if UIApplication.shared.applicationState == .background {
            stay()                          // the connection is always down there: decided when the app is back
        } else if on, leaving == nil {      // one wait only: the connector tries again every few seconds
            let w = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self = self else { return }
                    self.leaving = nil
                    if !ClaudePresence.connected { self.on = false }
                }
            }
            leaving = w
            DispatchQueue.main.asyncAfter(deadline: .now() + ClaudePresence.grace, execute: w)
        }
    }

    private func stay() {
        leaving?.cancel()
        leaving = nil
    }
}

// MARK: - The overlay

struct PetOverlay: View {
    @ObservedObject var host: ExtensionHost
    // the pet stays out of the activity bar and the side bar (it covered Settings and OUTLINE / TIMELINE)
    var leadingInset: CGFloat = 0
    var trailingInset: CGFloat = 0
    @StateObject private var brain = PetBrain()
    @ObservedObject private var settings = SettingsStore.shared       // the status bar can be hidden
    @ObservedObject private var claude = ClaudePresence.shared

    var body: some View {
        if let pet = host.pet, LaunchOptions.current.pets {
            GeometryReader { geo in
                let bottom = geo.size.height - (settings.showStatusBar ? VS.statusBarHeight : 0)
                let st = brain.s
                ZStack(alignment: .topLeading) {
                    if let b = st.boneX {
                        let bite: CGFloat = st.state == .eat ? max(0.35, 1 - CGFloat(st.tick % 20) / 24) : 1
                        BoneTreat()
                            .scaleEffect(x: bite, y: 1)
                            .position(x: b, y: bottom - 6)
                    }
                    if let b = st.ballX {
                        Circle()
                            .fill(Color(hex: 0xD7E84A))
                            .overlay(Circle().stroke(Color(hex: 0x6A7420), lineWidth: 1.2))
                            .frame(width: 10, height: 10)
                            .position(x: b, y: bottom - 6)
                    }
                    petBody(pet, st)
                        .position(x: st.x, y: bottom - 22 - st.lift)
                }
                .onAppear {
                    brain.width = geo.size.width
                    brain.start()
                }
                .onChange(of: geo.size.width) { _, w in brain.width = w }
            }
            .padding(.leading, leadingInset).padding(.trailing, trailingInset)
            .onDisappear { brain.stop() }
            .onChange(of: host.petJump) { _, _ in brain.tapped() }
            .onChange(of: host.petMoodTick) { _, _ in brain.react(host.petMood) }
        }
    }

    @ViewBuilder private func petBody(_ pet: String, _ st: PetSnapshot) -> some View {
        ZStack(alignment: .bottom) {
            if let sp = PetSpecies.of(pet == "claude" && !claude.on ? "dog" : pet) {
                PixelPet(species: sp, frame: st.frame, facingRight: st.facingRight)
            } else {
                Text(pet).font(.system(size: 30))
                    .scaleEffect(x: st.facingRight ? -1 : 1, y: 1)
                    .frame(width: 60, height: 44)
            }
            decorations(st)
        }
        .frame(width: 60, height: 44)
        .overlay(alignment: .bottom) {
            VStack(spacing: 1) {
                if let b = host.petBubble {
                    Text(b)
                        .font(.system(size: 12)).foregroundStyle(VS.fg)
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(VS.widget, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(VS.widgetBorder, lineWidth: 1))
                        .frame(width: 240)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.center)
                }
                if !host.petName.isEmpty && st.state != .sleep {
                    Text(host.petName).font(.system(size: 9, weight: .semibold)).foregroundStyle(VS.descFg)
                }
            }
            .fixedSize()
            .offset(y: -46)
            .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .onTapGesture { host.petTapped() }
        // long press: a list (fixed, in the middle of the window: a menu attached to a pet that
        // moves 12 times a second made SwiftUI redraw forever)
        .onLongPressGesture(minimumDuration: 0.45) { showPetMenu(sleeping: st.state == .sleep) }
        .agentControl("pet", "Your pet\(host.petName.isEmpty ? "" : " " + host.petName): tap to make it jump") { host.petTapped() }
        .agentControl("pet/menu", "Play with your pet (ball, treat, pet, sleep)") { showPetMenu(sleeping: st.state == .sleep) }
    }

    private func showPetMenu(sleeping: Bool) {
        let h = host
        let items = ["Throw the Ball 🎾", "Give a Treat 🦴", "Pet ♥", sleeping ? "Wake Up" : "Put to Sleep"]
        h.quickPick = ExtQuickPick(placeholder: "Play with your pet", items: items) { i in
            switch i {
            case 0: h.petReact("ball")
            case 1: h.petReact("treat")
            case 2:
                h.petTapped()
                h.petReact("love")
            case 3: h.petReact(sleeping ? "wake" : "sleep")
            default: break
            }
        }
    }

    static func phase(_ t: Int, _ period: Int) -> CGFloat {
        CGFloat(t % period) / CGFloat(period)
    }

    // Zzz while it sleeps, hearts when it's happy, a drop when it's sad, ! when it wakes up
    @ViewBuilder private func decorations(_ st: PetSnapshot) -> some View {
        let t = st.tick
        switch st.state {
        case .sleep:
            ForEach(0..<3, id: \.self) { k in
                ZzzMark(phase: PetOverlay.phase(t + k * 12, 36), right: st.facingRight)
            }
        case .eat:
            ForEach(0..<3, id: \.self) { k in
                Rectangle().fill(Color(hex: 0xE8D2A6))
                    .frame(width: 2, height: 2)
                    .offset(x: (st.facingRight ? 16 : -16) + CGFloat(k * 3 - 3), y: -6 - CGFloat((t + k * 2) % 6))
            }
        case .happy:
            ForEach(0..<2, id: \.self) { k in
                HeartMark(phase: PetOverlay.phase(t + k * 7, 14), index: k)
            }
        case .sad:
            let side: CGFloat = st.facingRight ? 18 : -18
            let drop: CGFloat = CGFloat(t % 12) - 34
            Text("💧").font(.system(size: 10)).offset(x: side, y: drop)
        case .startled:
            Text("!").font(.system(size: 16, weight: .heavy)).foregroundStyle(Color(hex: 0xCCA700)).offset(y: -40)
        default:
            EmptyView()
        }
    }
}


// The treat: a small bone-shaped biscuit, in pixels
struct BoneTreat: View {
    var body: some View {
        Canvas { ctx, _ in
            let rows = [".oo....oo.", "oxxooooxxo", ".oxxxxxxo.", "oxxooooxxo", ".oo....oo."]
            for (y, r) in rows.enumerated() {
                for (x, ch) in r.enumerated() where ch != "." {
                    let c: Color = ch == "o" ? Color(hex: 0x9C7A45) : Color(hex: 0xF1DDB0)
                    ctx.fill(Path(CGRect(x: CGFloat(x) * 1.6, y: CGFloat(y) * 1.6, width: 1.7, height: 1.7)), with: .color(c))
                }
            }
        }
        .frame(width: 16, height: 8)
    }
}
