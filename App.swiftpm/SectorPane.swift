import SwiftUI

// MARK: - Dove si perde in qualifica: distacco nei tre settori, sulla stessa scala

struct SectorPane: View {
    @ObservedObject var vm: ViewModel
    let size: CGSize
    var still = false

    private struct Entry {
        let driver: Driver
        let color: Color
        let sectors: [Double?]              // s dal migliore in quel settore
    }

    var body: some View {
        if let r = vm.qualiResult, !r.rows.isEmpty {
            let list: [Entry] = entries(r)
            VStack(spacing: 0) {
                GeometryReader { g in
                    let need: CGFloat = 46 + CGFloat(list.count) * 14
                    if need > g.size.width && !still {
                        ScrollView(.horizontal) { chart(list, CGSize(width: need, height: g.size.height)).frame(width: need) }
                    } else {
                        chart(list, g.size)
                    }
                }
                .background(Theme.plot)
                PaneNote(text: "Each driver’s best sectors, which can come from different laps. Same scale in all three; bars that reach the top are off the scale.")
            }
            .accessibilityIdentifier("sectors")
        } else if vm.qualiResult != nil {
            PaneNote(text: "No valid laps in this session.")
        } else {
            PartNote(vm: vm, part: .qualifica, wait: "Reading the session’s laps…")
        }
    }

    private func entries(_ r: QualiResult) -> [Entry] {
        let best: [[Double?]] = r.rows.map { row in
            let laps: [QLap] = row.segLaps.flatMap { $0 }
            return [laps.compactMap { $0.s1 }.min(), laps.compactMap { $0.s2 }.min(), laps.compactMap { $0.s3 }.min()]
        }
        let top: [Double?] = (0..<3).map { k in best.compactMap { $0[k] }.min() }
        return zip(r.rows, best).map { row, b in
            Entry(driver: row.driver, color: row.color, sectors: (0..<3).map { k in b[k].flatMap { v in top[k].map { v - $0 } } })
        }
    }

    private func chart(_ list: [Entry], _ size: CGSize) -> some View {
        let left: CGFloat = 40
        let step: CGFloat = (size.width - left - 6) / CGFloat(max(list.count, 1))
        let tight: Bool = step < 24                     // sigle su due righe alternate
        let lane: CGFloat = (size.height - (tight ? 28 : 18)) / 3
        // Un solo giro rovinato non schiaccia gli altri
        let all: [Double] = list.flatMap { $0.sectors.compactMap { $0 } }.sorted()
        let scale: Double = max(percentile(all, 0.95) * 1.15, 0.1)
        return Canvas { ctx, _ in
            for k in 0..<3 {
                let top: CGFloat = CGFloat(k) * lane + 16, floor: CGFloat = CGFloat(k + 1) * lane - 2
                for v in PlotMath.ticks(0, scale, count: max(2, Int(lane / 40))) {
                    let y: CGFloat = floor - CGFloat(v / scale) * (floor - top)
                    guard y >= top - 1 else { continue }
                    ctx.fill(Path(CGRect(x: left, y: y, width: size.width - left - 6, height: 1)), with: .color(Theme.grid))
                    ctx.draw(Text(v == 0 ? "0" : String(format: "+%.1f", v)).font(.system(size: 9)).monospacedDigit().foregroundStyle(Theme.dim),
                             at: CGPoint(x: left - 4, y: y), anchor: .trailing)
                }
                ctx.draw(Text("Sector \(k + 1) · s").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.dim),
                         at: CGPoint(x: 4, y: CGFloat(k) * lane + 7), anchor: .leading)
                for (i, e) in list.enumerated() {
                    let x: CGFloat = left + CGFloat(i) * step
                    guard let g = e.sectors[k] else {
                        ctx.draw(Text("–").font(.system(size: 9)).foregroundStyle(Theme.faint), at: CGPoint(x: x + step / 2, y: floor - 6))
                        continue
                    }
                    let h: CGFloat = CGFloat(min(g / scale, 1)) * (floor - top)
                    let on: Bool = vm.selected.isEmpty || vm.selected.contains(e.driver)
                    ctx.fill(Path(CGRect(x: x + step * 0.16, y: floor - max(h, 1), width: step * 0.68, height: max(h, 1))), with: .color(e.color.opacity(on ? 0.95 : 0.4)))
                    if step > 27 {
                        let text: String = g < 0.0005 ? "best" : String(format: "%.2f", g)
                        ctx.draw(Text(text).font(.system(size: 9, weight: g < 0.0005 ? .bold : .regular)).monospacedDigit()
                            .foregroundStyle(g < 0.0005 ? Theme.best : Theme.text), at: CGPoint(x: x + step / 2, y: max(floor - h - 6, top - 6)))
                    }
                }
            }
            for (i, e) in list.enumerated() {
                ctx.draw(Text(e.driver.label).font(.system(size: 9, weight: .bold)).foregroundStyle(e.color),
                         at: CGPoint(x: left + (CGFloat(i) + 0.5) * step, y: size.height - (tight && i % 2 == 0 ? 19 : 9)))
            }
        }
        .contentShape(Rectangle())
        .gesture(SpatialTapGesture().onEnded { t in
            let i = Int((t.location.x - left) / max(step, 1)), k = Int(t.location.y / max(lane, 1))
            guard list.indices.contains(i) else { return }
            let d: Driver = list[i].driver
            if !vm.selected.contains(d) { vm.toggle(d) }
            // Il clic su un settore porta anche le tracce su quel settore
            if let c = vm.comparison, c.sectorMarks.count == 2, k < 3 {
                let e: [Double] = [0, c.sectorMarks[0], c.sectorMarks[1], c.length]
                vm.focus.set(e[k]...e[k + 1], label: "S\(k + 1)", length: c.length)
            }
        })
        .accessibilityLabel("Gap to the best in each sector")
        .accessibilityIdentifier("sectors.plot")
    }
}
