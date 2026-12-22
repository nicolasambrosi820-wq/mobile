import SwiftUI

/// Taglia solo i lati bassi: sopra, la testa può uscire dalla carta.
private struct OpenTop: Shape {
    var radius: CGFloat
    var rise: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(radius, rise) }
        set { radius = newValue.first; rise = newValue.second }
    }
    func path(in r: CGRect) -> Path {
        UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: radius, bottomTrailingRadius: radius, topTrailingRadius: 0, style: .continuous)
            .path(in: CGRect(x: r.minX, y: r.minY - rise, width: r.width, height: r.height + rise))
    }
}

/// Una carta: chiusa sta nella pila, aperta riempie lo schermo. È sempre la stessa vista, così il passaggio è continuo.
struct PassView: View, Animatable {
    let doc: Doc
    let open: Bool
    /// 0 = chiusa nella pila, 1 = a tutto schermo. Durante il passaggio ogni pezzo segue questo numero.
    var progress: CGFloat
    let closed: CGSize
    let screen: CGSize
    let insets: EdgeInsets
    let side: Int
    let glass: Namespace.ID
    let pick: (Int) -> Void
    let close: () -> Void
    let show: () -> Void
    let share: () -> Void
    let edit: () -> Void

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    @Environment(Store.self) private var store
    @Namespace private var chip
    @State private var low: CGFloat = 330
    @State private var copied: String?

    private var tint: Tint { doc.palette }
    private var column: CGFloat { min(screen.width, 520) }
    private var digital: Bool { side == 0 }
    private func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * progress }
    /// Da 0 a 1 mentre progress passa da "a" a "b".
    private func ramp(_ a: CGFloat, _ b: CGFloat) -> Double {
        let t: CGFloat = min(1, max(0, (progress - a) / (b - a)))
        return Double(t * t * (3 - 2 * t))
    }

    var body: some View {
        let w: CGFloat = mix(closed.width, screen.width), h: CGFloat = mix(closed.height, screen.height)
        let round: CGFloat = max(0, mix(skin != nil ? closed.width * 0.037 : 32, 0))
        ZStack(alignment: .topLeading) {
            Glow(tint: tint)
                .overlay { edge.opacity(1 - ramp(0, 0.4)) }
                .clipShape(.rect(cornerRadius: round, style: .continuous))
                .shadow(color: .black.opacity(0.42 * (1 - ramp(0.5, 1))), radius: 22, y: -8)
                .opacity(skin == nil ? 1 : ramp(0, 0.3))
            art(w, h).clipShape(OpenTop(radius: round, rise: 120))
            if open || progress > 0.01 { inside(w, h, round: round) }
            if skin == nil { closedText.frame(width: closed.width, height: max(1, h)).opacity(1 - ramp(0.02, 0.24)).allowsHitTesting(false) }
        }
        .frame(width: max(1, w), height: max(1, h), alignment: .topLeading)
        .foregroundStyle(.white)
        .sensoryFeedback(.success, trigger: copied) { $1 != nil }
    }

    /// Quello che si vede solo da aperta. Ha sempre la misura dello schermo ed è tagliato dalla carta: non può uscire.
    private func inside(_ w: CGFloat, _ h: CGFloat, round: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [tint.dark.opacity(0), tint.dark.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                .frame(height: low + insets.bottom + 40)
                .frame(height: screen.height, alignment: .bottom)
                .allowsHitTesting(false)
                .opacity(ramp(0.3, 0.8))
            heroes(screen.width, screen.height)
                .scaleEffect(0.9 + 0.1 * min(1, progress))
                .opacity(ramp(0.45, 0.9))
            chrome(screen.width)
                .opacity(ramp(0.5, 0.95))
                .offset(y: (1 - min(1, progress)) * 30)
        }
        .frame(width: screen.width, height: screen.height)
        .offset(x: (w - screen.width) / 2)
        .frame(width: max(1, w), height: max(1, h), alignment: .topLeading)
        .clipShape(.rect(cornerRadius: round, style: .continuous))
        .allowsHitTesting(open)
    }

    private var edge: some View {
        RoundedRectangle(cornerRadius: 32, style: .continuous)
            .strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.1)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8)
    }

    // MARK: scritta gigante e persona

    private var skin: UIImage? { doc.hero == .skin ? doc.skin.flatMap(store.image) : nil }
    private var cutout: UIImage? { doc.kind.hasFace ? doc.portrait.flatMap(store.image) : nil }
    /// Dove finisce la zona libera, sopra pannello e pulsanti.
    private func floor(_ h: CGFloat) -> CGFloat { h - insets.bottom - 8 - low }

    /// Carta e codice insieme, centrati nello spazio libero.
    private func skinTop(_ h: CGFloat) -> CGFloat {
        let sh: CGFloat = (column - 44) / CardMetrics.ratio
        let free: CGFloat = floor(h) - insets.top - 72
        let used: CGFloat = sh + (doc.barcode == nil ? 0 : 22 + codeHeight(h))
        return insets.top + 72 + max(0, (free - used) / 2)
    }
    private func codeHeight(_ h: CGFloat) -> CGFloat {
        let sh: CGFloat = (column - 44) / CardMetrics.ratio
        return min(226, max(110, floor(h) - insets.top - 72 - sh - 40))
    }

    @ViewBuilder private func art(_ w: CGFloat, _ h: CGFloat) -> some View {
        let full: CGFloat = screen.height
        let tall: CGFloat = min(312, max(200, floor(full) - insets.top - 120))
        let ph: CGFloat = mix(228, tall)
        let bottom: CGFloat = mix(closed.height, floor(full) + 56)
        let isDays = doc.hero == .days, isPerson = doc.hero == .person
        ZStack(alignment: .topLeading) {
            if !doc.ghost.isEmpty, isPerson || cutout == nil {
                Text(doc.ghost)
                    .font(.system(size: isDays ? 190 : 116, weight: .heavy)).tracking(isDays ? -10 : -6)
                    .lineLimit(1).minimumScaleFactor(0.3)
                    .foregroundStyle(LinearGradient(colors: [.white, .white.opacity(0.5)], startPoint: .top, endPoint: .bottom))
                    .frame(width: column - 28)
                    .opacity(isPerson ? 0.15 + 0.85 * ramp(0.15, 0.85) : 0.15 * (1 - ramp(0, 0.4)))
                    .opacity(digital ? 1 : 0)
                    .parallax(mix(5, 10))
                    .position(x: isDays ? mix(closed.width - 110, w / 2) : w / 2, y: mix(isDays ? 78 : 112, floor(full) + 38 - tall))
            }
            if let img = skin {
                // La stessa carta: chiusa riempie il suo posto, aperta sale in alto.
                let sw: CGFloat = mix(closed.width, min(screen.width, column) - 44)
                let sh: CGFloat = sw / CardMetrics.ratio
                let openY: CGFloat = skinTop(full) + (column - 44) / CardMetrics.ratio / 2
                Image(uiImage: img).resizable().frame(width: sw, height: sh)
                    .clipShape(.rect(cornerRadius: sw * 0.037, style: .continuous))
                    .shadow(color: .black.opacity(0.42), radius: 24, y: mix(-8, 18))
                    .parallax(mix(0, 16))
                    .position(x: w / 2, y: mix(closed.height / 2, openY))
                    .opacity(digital ? 1 : 0)
                    .scaleEffect(digital ? 1 : 0.9)
            }
            if let img = cutout {
                let pw: CGFloat = ph * img.size.width / max(1, img.size.height)
                Image(uiImage: img).resizable().frame(width: pw, height: ph)
                    .shadow(color: tint.dark.opacity(0.65), radius: 20, x: mix(-8, 0), y: 10)
                    .parallax(mix(9, 26))
                    .position(x: mix(closed.width - pw / 2 + 6, w / 2), y: bottom - ph / 2 + 3)
                    .opacity(isPerson ? 1 : 1 - ramp(0.02, 0.3))
                    .opacity(digital ? 1 : 0)
                    .scaleEffect(digital ? 1 : 0.92)
            }
        }
        .frame(width: max(1, w), height: max(1, h), alignment: .topLeading)
        .animation(.spring(response: 0.45, dampingFraction: 0.86), value: side)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: chiusa

    private var closedText: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(doc.name).font(.system(size: 19, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 8)
                if cutout == nil, let t = note { Text(t).font(.system(size: 17, weight: .medium)).opacity(0.85).fixedSize() }
            }
            Spacer(minLength: 0)
            if let e = doc.expiryText, cutout != nil {
                Text(e).font(.system(size: 14, weight: .semibold)).padding(.bottom, 6)
            }
            Text(title).font(.system(size: 34, weight: .bold)).tracking(-1.1).lineSpacing(-4)
                .lineLimit(2).minimumScaleFactor(0.5)
                .frame(maxWidth: cutout == nil ? .infinity : 190, alignment: .leading)
        }
        .padding(24)
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        if case .word = doc.hero { return doc.maskedNumber }
        if let r = doc.route, !r.isEmpty, doc.hero == .days { return r }
        if !doc.holder.isEmpty { return doc.holder.split(separator: " ", maxSplits: 1).joined(separator: "\n") }
        if doc.hero == .days, cutout != nil, let n = note { return n.replacingOccurrences(of: " ", with: "\n") }
        return ""
    }

    private var note: String? {
        if doc.hero == .days {
            let d = doc.daysLeft ?? 0
            return d < 0 ? "Scaduto" : d == 0 ? "Scade oggi" : d == 1 ? "1 giorno" : "\(d) giorni"
        }
        return doc.expiryText ?? doc.expiry.map { $0.formatted(.dateTime.year()) }
    }

    // MARK: aperta

    @ViewBuilder private func heroes(_ w: CGFloat, _ h: CGFloat) -> some View {
        let top: CGFloat = insets.top + 72
        let room: CGFloat = max(120, floor(h) - top - 10)
        ZStack {
            if side > 0 {
                FlipSides(sides: doc.backs, angle: 180 * Double(side - 1))
                    .animation(.spring(response: 0.58, dampingFraction: 0.82), value: side)
                    .padding(.horizontal, 18)
                    .parallax(14)
                    .onTapGesture(perform: show)
                    .transition(.scale(scale: 0.8).combined(with: .opacity).combined(with: .offset(y: 40)))
            } else {
                switch doc.hero {
                case .person: Color.clear.allowsHitTesting(false)
                case .skin:
                    if let c = doc.barcode {
                        let sh: CGFloat = (column - 44) / CardMetrics.ratio
                        slab(c, height: codeHeight(h)).onTapGesture(perform: show)
                            .position(x: column / 2, y: skinTop(h) + sh + 22 + codeHeight(h) / 2 - top)
                            .transition(.offset(y: 40).combined(with: .opacity))
                    } else { Color.clear.allowsHitTesting(false) }
                case .days: DaysRing(doc: doc).frame(maxWidth: 302, maxHeight: 302).parallax(18).transition(.scale(scale: 0.8).combined(with: .opacity))
                case .code: if let c = doc.barcode { slab(c).onTapGesture(perform: show).transition(.scale(scale: 0.86).combined(with: .opacity)) }
                case .word(let t):
                    Text(t).font(.system(size: 150, weight: .heavy)).tracking(-7).lineLimit(1).minimumScaleFactor(0.4).parallax(20)
                case .symbol:
                    Image(systemName: doc.kind.symbol).resizable().scaledToFit().fontWeight(.medium).frame(width: 150, height: 150)
                        .foregroundStyle(LinearGradient(colors: [.white, .white.opacity(0.55)], startPoint: .top, endPoint: .bottom)).parallax(20)
                }
            }
        }
        .frame(width: column, height: room)
        .position(x: w / 2, y: top + room / 2)
        .animation(.spring(response: 0.48, dampingFraction: 0.84), value: side == 0)
    }

    private func slab(_ c: Code, height: CGFloat = 340) -> some View {
        VStack(spacing: 16) {
            CodeView(code: c)
            Text(c.value).font(.system(size: 18, weight: .semibold)).tracking(1.2).lineLimit(1).minimumScaleFactor(0.5)
        }
        .foregroundStyle(.black)
        .padding(.horizontal, 18).padding(.top, 28).padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: height)
        .background {
            // L'ombra è solo della targhetta: sul bianco intorno alle barre non deve cadere niente.
            RoundedRectangle(cornerRadius: 34, style: .continuous).fill(.white)
                .shadow(color: tint.dark.opacity(0.6), radius: 34, y: 24)
        }
        .padding(.horizontal, 20)
        .parallax(12)
    }

    private func chrome(_ w: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(doc.name).font(.system(size: 21, weight: .semibold)).lineLimit(1)
                Spacer()
                circle("xmark", "Chiudi", size: 48, action: close)
            }
            .padding(.leading, 24).padding(.trailing, 18)
            .padding(.top, insets.top + 6)
            Spacer(minLength: 0)
            VStack(spacing: 0) {
                if doc.faces > 1 { segments.padding(.bottom, 14) }
                if !doc.holder.isEmpty || !rows.isEmpty { panel.padding(.bottom, 16) }
                HStack(spacing: 14) {
                    circle("square.and.arrow.up", "Condividi", size: 56, action: share).disabled(doc.pages.isEmpty)
                    Button(action: show) { Text("Mostra").font(.system(size: 17, weight: .semibold)).frame(width: 170, height: 56).contentShape(.capsule) }
                        .buttonStyle(.plain).glassEffect(.clear.interactive(), in: .capsule).disabled(doc.sides.isEmpty)
                    circle("slider.horizontal.3", "Modifica", size: 56, action: edit)
                }
            }
            .padding(.horizontal, 14)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { low = $0 }
            .padding(.bottom, insets.bottom + 8)
        }
        .frame(width: column)
        .frame(width: w)
    }

    private func circle(_ s: String, _ label: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: s).font(.system(size: 18, weight: .semibold)).frame(width: size, height: size).contentShape(.circle) }
            .buttonStyle(.plain).glassEffect(.clear.interactive(), in: .circle).accessibilityLabel(label)
    }

    private var segments: some View {
        HStack(spacing: 0) {
            ForEach(0..<doc.faces, id: \.self) { i in
                Button { pick(i) } label: {
                    Text(doc.faceName(i)).font(.system(size: 14.5, weight: .semibold)).lineLimit(1)
                        .opacity(i == side ? 1 : 0.75)
                        .padding(.horizontal, doc.faces > 4 ? 11 : 17).frame(height: 38)
                        .background { if i == side { Capsule().fill(.white.opacity(0.24)).matchedGeometryEffect(id: "on", in: chip) } }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(i == side ? .isSelected : [])
            }
        }
        .padding(4)
        .glassEffect(.clear, in: .capsule)
        .animation(.spring(response: 0.36, dampingFraction: 0.82), value: side)
    }

    private struct Row { let name: String, shown: String, copy: String, wide: Bool }
    private func day(_ d: Date) -> String { d.formatted(.dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "it"))) }

    private var rows: [Row] {
        var r: [Row] = []
        if let v = doc.route, !v.isEmpty { r.append(Row(name: "Tratta", shown: v, copy: v, wide: true)) }
        if !doc.number.isEmpty { r.append(Row(name: "Numero", shown: doc.maskedNumber, copy: doc.number, wide: doc.maskedNumber.count > 13)) }
        if let d = doc.validFrom { r.append(Row(name: "Valido dal", shown: day(d), copy: day(d), wide: false)) }
        if let d = doc.expiry { r.append(Row(name: (doc.daysLeft ?? 0) < 0 ? "Scaduta il" : doc.validFrom == nil ? "Scade il" : "Fino al", shown: day(d), copy: day(d), wide: false)) }
        if !doc.taxCode.isEmpty, doc.hero != .code { r.append(Row(name: "Codice fiscale", shown: doc.taxCode, copy: doc.taxCode, wide: true)) }
        if !doc.notes.isEmpty { r.append(Row(name: "Note", shown: doc.notes, copy: doc.notes, wide: true)) }
        return r
    }

    /// Due per riga quando ci stanno.
    private var lines: [[Row]] {
        var out: [[Row]] = []
        for r in rows {
            if !r.wide, let last = out.last, last.count == 1, !last[0].wide { out[out.count - 1].append(r) } else { out.append([r]) }
        }
        return out
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 13) {
            if !doc.holder.isEmpty { Text(doc.holder).font(.system(size: 25, weight: .bold)).tracking(-0.6).lineLimit(1).minimumScaleFactor(0.6) }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .top, spacing: 10) { ForEach(line, id: \.name) { cell($0) } }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24).padding(.vertical, 20)
        .glassEffect(.clear, in: .rect(cornerRadius: 34))
    }

    private func cell(_ r: Row) -> some View {
        let on = copied == r.name
        return Button {
            UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: r.copy]], options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(120)])
            withAnimation(.snappy) { copied = r.name }
            Task { try? await Task.sleep(for: .seconds(1.3)); if copied == r.name { withAnimation(.smooth) { copied = nil } } }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(on ? "Copiato" : r.name).font(.system(size: 13, weight: .medium)).opacity(on ? 1 : 0.72).contentTransition(.opacity)
                Text(r.shown).font(.system(size: 17, weight: .semibold)).lineLimit(r.name == "Note" ? 3 : 1).minimumScaleFactor(0.6).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Copia")
    }
}

/// Una tacca per ogni giorno dell'abbonamento: si spengono man mano.
struct DaysRing: View {
    let doc: Doc
    @State private var lit = 0.0

    var body: some View {
        let left = max(0, doc.daysLeft ?? 0)
        let total: Int = {
            guard let f = doc.validFrom, let e = doc.expiry else { return max(30, left) }
            return max(1, (Calendar.current.dateComponents([.day], from: f, to: e).day ?? 30) + 1)
        }()
        let marks = min(60, max(12, total))
        let share: Double = min(1, Double(left) / Double(total))
        ZStack {
            Ticks(count: marks, share: lit)
            VStack(spacing: 2) {
                Text("\(left)").font(.system(size: 140, weight: .heavy)).tracking(-4).lineLimit(1).minimumScaleFactor(0.4).contentTransition(.numericText()).padding(.trailing, 4)
                Text(caption(left)).font(.system(size: 22, weight: .semibold)).opacity(0.92)
            }
            .padding(48)
        }
        .aspectRatio(1, contentMode: .fit)
        .onAppear { withAnimation(.easeOut(duration: 0.9).delay(0.15)) { lit = share } }
        .accessibilityElement(children: .combine)
    }

    private func caption(_ left: Int) -> String {
        switch doc.validity {
        case .expired: "scaduto"
        case .future: "giorni, non ancora attivo"
        default: left == 0 ? "scade oggi" : left == 1 ? "giorno" : "giorni"
        }
    }
}

private struct Ticks: View, Animatable {
    let count: Int
    var share: Double
    nonisolated var animatableData: Double {
        get { share }
        set { share = newValue }
    }
    var body: some View {
        Canvas { c, size in
            let r: CGFloat = min(size.width, size.height) / 2
            let on: Double = share * Double(count)
            for i in 0..<count {
                let lit = Double(i) + 0.5 <= on
                var t = c
                t.translateBy(x: size.width / 2, y: size.height / 2)
                t.rotate(by: .degrees(Double(i) * 360 / Double(count)))
                let bar = CGRect(x: count > 40 ? -1.4 : -2, y: -r + 2, width: count > 40 ? 2.8 : 4, height: lit ? 30 : 20)
                t.fill(Path(roundedRect: bar, cornerRadius: 2), with: .color(.white.opacity(lit ? 1 : 0.24)))
            }
        }
    }
}
