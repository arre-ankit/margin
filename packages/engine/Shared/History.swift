import MarginCore
import SwiftUI

/// Go back to any day and see what you knew. Each loop of the pen is a note.
struct HistoryView: View {
	let open: (Entry) -> Void
	@ObservedObject private var store = Store.shared
	@State private var day: Int?
	@State private var playing = false
	@State private var all = false
	@State private var width: CGFloat = 1
	private let calendar = Calendar.current
	private var side: CGFloat { width < 600 ? 20 : 28 }

	var body: some View {
		let notes = store.kept.notes
		ScrollView {
			if let first = notes.first { rewind(first.date) }
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.ground)
		.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = max(1, $0) }
		.overlay { if notes.isEmpty { ContentUnavailableView(Words.history, systemImage: "clock.arrow.circlepath", description: Text(Words.noHistory)) } }
		.navigationTitle(Words.history)
	}

	private func start(_ ago: Int) -> Date { calendar.date(byAdding: .day, value: -ago, to: calendar.startOfDay(for: Date()))! }

	private func rewind(_ first: Date) -> some View {
		// From your first note, but at least a month so the line has some length, and at most a year.
		let days = min(365, max(30, calendar.dateComponents([.day], from: calendar.startOfDay(for: first), to: start(0)).day ?? 0))
		let at = min(day ?? days, days)
		let from = start(days - at)
		let until = start(days - at - 1)
		let limit = until.timeIntervalSince1970 * 1000
		let known = store.kept.notes.prefix { $0.created_at < limit }
		let things = store.kept.things.prefix { $0.created_at < limit }.count
		let here = Array(known.reversed().prefix { $0.date >= from })
		let fewer = store.kept.notes.count - known.count
		return VStack(alignment: .leading, spacing: 0) {
			let row = width < 700 ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14)) : AnyLayout(HStackLayout(alignment: .bottom, spacing: 40))
			row {
				VStack(alignment: .leading, spacing: 4) {
					Text(Words.knewOn).foregroundStyle(.secondary)
					Text(at == days ? "Today" : title(from)).font(Look.book(width < 700 ? 46 : 78, .light)).tracking(-2).lineLimit(1).minimumScaleFactor(0.5)
						.accessibilityAddTraits(.isHeader)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				VStack(alignment: .leading, spacing: 12) {
					// Two lines are always kept, so the pen line below never moves while you drag.
					Text("\(count(known.count, "note")) across \(count(things, "thing"))\(fewer > 0 ? ", \(fewer) fewer than now" : "").")
						.font(Look.book(20, .regular)).lineLimit(2, reservesSpace: true)
					Button(playing ? "Stop" : "Play the last \(days) days") {
						if !playing { day = 0 }
						playing.toggle()
					}
					.buttonStyle(MarkerButton())
				}
				.frame(maxWidth: .infinity, alignment: .leading)
			}
			.padding(.horizontal, side)
			PenLine(perDay: perDay(days), at: at) { new in
				playing = false
				day = new
			}
			.padding(.horizontal, side).padding(.top, 30)
			HStack {
				ForEach([0, 0.25, 0.5, 0.75, 1], id: \.self) { f in
					Text(f == 1 ? "Today" : shortDay(start(days - Int(f * Double(days))))).lineLimit(1)
					if f < 1 { Spacer(minLength: 2) }
				}
			}
			.font(.footnote).foregroundStyle(.secondary).padding(.horizontal, side).padding(.top, 8).accessibilityHidden(true)
			VStack(alignment: .leading, spacing: 18) {
				if here.isEmpty { Text(Words.quietDay).foregroundStyle(.secondary) } else {
					Masonry(gap: 30, ideal: 300) { ForEach(all ? here : Array(here.prefix(3))) { NoteLine(e: $0, open: open) } }
					if here.count > 3 && !all { Button("Show all \(here.count)") { all = true }.buttonStyle(.borderless) }
				}
			}
			.frame(maxWidth: .infinity, minHeight: 170, alignment: .topLeading).padding(.horizontal, side).padding(.top, 34)
		}
		.padding(.vertical, 20)
		.onChange(of: day) { all = false }
		.task(id: playing) {
			guard playing else { return }
			// About seven seconds, however long the history is.
			let step = max(1, Int((Double(days) / 100).rounded(.up)))
			while !Task.isCancelled, (day ?? days) < days {
				guard (try? await Task.sleep(for: .seconds(max(0.07, 7 / Double(days))))) != nil else { return }
				day = min(days, (day ?? days) + step)
			}
			if !Task.isCancelled { playing = false }
		}
	}
	private func title(_ d: Date) -> String {
		d.formatted(calendar.isDate(d, equalTo: Date(), toGranularity: .year) ? .dateTime.day().month(.wide) : .dateTime.day().month(.wide).year())
	}
	private func perDay(_ days: Int) -> [Int] {
		var n = [Int](repeating: 0, count: days + 1)
		let starts = (0...days + 1).map { start(days - $0).timeIntervalSince1970 * 1000 }
		var d = 0
		for x in store.kept.notes where x.created_at >= starts[0] {
			while d < days && x.created_at >= starts[d + 1] { d += 1 }
			n[d] += 1
		}
		return n
	}
}

/// One loop is one note. Quiet days are a straight line.
private struct PenLine: View {
	let perDay: [Int]
	let at: Int
	let pick: (Int) -> Void
	/// Past this many notes a day is solid ink, so more loops would only slow the line down.
	private static let most = 16

	var body: some View {
		GeometryReader { room in
			let width = room.size.width
			let x = CGFloat(at + 1) / CGFloat(perDay.count) * width
			Canvas { g, full in
				// The nib hangs over the ends, so the drawing is a little wider than the line.
				g.translateBy(x: 12, y: 0)
				let size = CGSize(width: full.width - 24, height: full.height)
				let line = path(size)
				let ink = StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
				g.stroke(line, with: .style(.quaternary), style: ink)
				g.drawLayer { past in
					past.clip(to: Path(CGRect(x: -20, y: -20, width: x + 20, height: size.height + 40)))
					past.stroke(line, with: .color(Look.pen), style: ink)
				}
				g.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: size.height - 22)), with: .color(Paint.flag))
				var nib = Path()
				nib.addArc(center: CGPoint(x: x, y: size.height - 24), radius: 10, startAngle: .degrees(150), endAngle: .degrees(30), clockwise: false)
				nib.addLine(to: CGPoint(x: x, y: size.height - 6))
				nib.closeSubpath()
				g.fill(nib, with: .color(Paint.flag))
			}
			.padding(.horizontal, -12)
			.contentShape(Rectangle())
			.gesture(SpatialTapGesture().onEnded { choose($0.location.x, width) })
			.onSlide { choose($0, width) }
		}
		.frame(height: 150)
		#if os(macOS)
			.focusable().focusEffectDisabled()
			.onMoveCommand { if $0 == .left { step(-1) } else if $0 == .right { step(1) } }
		#endif
		.accessibilityElement().accessibilityLabel("Day").accessibilityValue(at == perDay.count - 1 ? "Today" : "\(perDay.count - 1 - at) days ago")
		.accessibilityAdjustableAction { step($0 == .increment ? 1 : -1) }
	}
	private func step(_ by: Int) { pick(max(0, min(perDay.count - 1, at + by))) }
	private func choose(_ x: CGFloat, _ width: CGFloat) { pick(max(0, min(perDay.count - 1, Int(x / width * CGFloat(perDay.count))))) }
	private func path(_ size: CGSize) -> Path {
		let floor = size.height - 24
		let dw = size.width / CGFloat(perDay.count)
		var p = Path()
		p.move(to: CGPoint(x: 0, y: floor))
		for (k, n) in perDay.enumerated() {
			let x = CGFloat(k) * dw
			if n == 0 {
				p.addLine(to: CGPoint(x: x + dw, y: floor - CGFloat((k * 7) % 3) * 0.5))
				continue
			}
			let loops = min(n, Self.most)
			let w = dw / CGFloat(loops)
			for j in 0..<loops {
				let wobble = 0.7 + CGFloat((k * 13 + j * 29) % 17) / 17 * 0.3
				let h = floor * min(0.98, 0.24 + 0.09 * CGFloat(n)) * wobble
				let (a, b) = (x + CGFloat(j) * w, x + CGFloat(j + 1) * w)
				let lean = max(4, h * 0.11)
				let top = CGPoint(x: (a + b) / 2, y: floor - h)
				p.addCurve(to: top, control1: CGPoint(x: a + lean * 1.5, y: floor - h * 0.3), control2: CGPoint(x: b + lean, y: floor - h))
				p.addCurve(to: CGPoint(x: b, y: floor), control1: CGPoint(x: a - lean, y: floor - h), control2: CGPoint(x: a - lean * 0.2, y: floor))
			}
		}
		return p
	}
}
