import SwiftUI
import VoltaISmart

struct DashboardView: View {
    @Environment(AppModel.self) private var model
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            ScrollView {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    VStack(alignment: .leading, spacing: 14) {
                        header(now: context.date)
                        if model.link == .needsReconnect { linkBanner }
                        if let error = model.lastError {
                            Text(error).font(VFont.bodySmall).foregroundStyle(VC.amberText)
                        }
                        hero
                        if let snapshot = model.reading?.snapshot {
                            panel(snapshot)
                            let alerts = CarAlert.of(snapshot: snapshot, charge: model.reading?.charge, soc: model.socPercent)
                            if !alerts.isEmpty { alertList(alerts) }
                            statusGrid(snapshot)
                            footer(now: context.date)
                        } else if !model.refreshing {
                            Note(kind: .caution, text: "No reading yet. Pull down to read your car.")
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
            }
            .refreshable { await model.refresh() }
            .background(VC.bg.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape").foregroundStyle(VC.textSoft)
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .toolbarBackground(VC.bg, for: .navigationBar)
            .sheet(isPresented: $showSettings) {
                SettingsView().presentationBackground(VC.surface)
            }
        }
        .task { await model.refreshIfStale() }
    }

    // MARK: Header

    private func header(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.identity.displayName)
                .font(VFont.headlineLarge).foregroundStyle(VC.text)
                .lineLimit(1)
            activityChip(now: now)
            sourceLine(now: now)
        }
    }

    private func activityChip(now: Date) -> some View {
        let (color, text) = activity(now: now)
        return HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(VFont.semibold(13)).foregroundStyle(color)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(color.opacity(0.14)))
        .overlay(Capsule().stroke(color.opacity(0.35), lineWidth: 1))
    }

    private func activity(now: Date) -> (Color, String) {
        guard let snapshot = model.reading?.snapshot else { return (VC.muted, "Waiting for the car") }
        let charge = model.reading?.charge
        if charge?.charging == true {
            if let minutes = charge?.minutesRemaining, minutes > 0 {
                return (VC.green, "Charging · full by ~\(Fmt.time(now.addingTimeInterval(Double(minutes) * 60)))")
            }
            let kw = charge?.powerKw ?? 0
            return (VC.green, kw > 0.1 ? "Charging · \(String(format: "%.1f", kw)) kW" : "Charging")
        }
        if charge?.pluggedIn == true { return (VC.blueSoft, "Plugged in") }
        if snapshot.isDriving {
            if let speed = snapshot.speedKmh, speed >= 1 { return (VC.gold, "Driving · \(Int(speed.rounded())) km/h") }
            return (VC.gold, "Switched on")
        }
        if snapshot.climateRunning { return (VC.muted, "Parked · AC on") }
        return (VC.muted, "Parked")
    }

    private func sourceLine(now: Date) -> some View {
        let (dot, text): (Color, String) = {
            if model.refreshing && model.readAt == nil { return (VC.gold, "Reading your car…") }
            guard let readAt = model.readAt else { return (VC.dim, "No battery reading yet") }
            if model.refreshing { return (VC.gold, "Reading your car…") }
            if now.timeIntervalSince(readAt) <= 3600 { return (VC.green, "Live · updated \(Fmt.ago(readAt, now: now))") }
            return (VC.amber, "Car data from \(Fmt.ago(readAt, now: now))")
        }()
        return HStack(spacing: 6) {
            Circle().fill(dot).frame(width: 7, height: 7)
            Text(text).font(VFont.bodyMedium).foregroundStyle(VC.muted)
        }
    }

    private var linkBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Car connection lost", systemImage: "exclamationmark.triangle")
                .font(VFont.titleMedium).foregroundStyle(VC.amberText)
            Text("Signed out by another app. Live data is paused.")
                .font(VFont.bodyMedium).foregroundStyle(VC.textSoft)
            Button("Reconnect") { Task { await model.reconnect() } }
                .font(VFont.labelLarge).foregroundStyle(VC.gold)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(VC.amber.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(VC.amber.opacity(0.45), lineWidth: 1))
    }

    // MARK: Hero

    private var shot: CarArt.Shot {
        guard let reading = model.reading else { return .locked }
        if reading.charge?.charging == true { return .charging }
        if reading.snapshot.lightsOn { return .lights }
        return reading.snapshot.locked ? .locked : .unlocked
    }

    @ViewBuilder
    private var hero: some View {
        if let image = CarArt.image(model: model.identity.model, shot: shot) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .frame(height: 210)
                .opacity(model.reading == nil ? 0.55 : 1)
                .animation(.easeOut(duration: 0.38), value: shot)
                .accessibilityHidden(true)
        }
    }

    // MARK: Panel

    private func panel(_ snapshot: VehicleSnapshot) -> some View {
        let soc = model.socPercent
        let low = (soc ?? 100) < 20
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(model.rangeKm.map { Fmt.int($0) } ?? "–")
                            .font(VFont.regular(46, relativeTo: .largeTitle))
                            .monospacedDigit()
                            .tracking(-1.5)
                            .accessibilityIdentifier("dashboard.range")
                        Text("km").font(VFont.regular(20)).foregroundStyle(VC.muted)
                    }
                    Text("car's range estimate").font(VFont.bodySmall).foregroundStyle(VC.muted)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(soc.map { "\(Int($0.rounded())) %" } ?? "– %")
                        .font(VFont.regular(46, relativeTo: .largeTitle))
                        .monospacedDigit()
                        .tracking(-1.5)
                        .foregroundStyle(low ? VC.amber : VC.text)
                        .accessibilityIdentifier("dashboard.soc")
                    if let odo = snapshot.odometerKm {
                        Text("Odometer \(Fmt.int(odo)) km").font(VFont.bodySmall).foregroundStyle(VC.muted)
                    }
                }
            }
            .foregroundStyle(VC.text)
            batteryBar(soc: soc, low: low)
            if let charge = model.reading?.charge, charge.pluggedIn || charge.charging {
                chargingDetails(charge)
            } else if let km = model.reading?.charge?.distanceSinceChargeKm, km > 0 {
                Text("\(Fmt.int(km)) km since the last charge").font(VFont.bodySmall).foregroundStyle(VC.muted)
            }
        }
        .padding(EdgeInsets(top: 18, leading: 20, bottom: 18, trailing: 20))
        .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(VC.panel))
    }

    private func batteryBar(soc: Double?, low: Bool) -> some View {
        let charging = model.reading?.charge?.charging == true
        let fill = charging ? VC.green : (low ? VC.amber : VC.gold)
        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(VC.panelTrack)
                Capsule().fill(fill)
                    .frame(width: geo.size.width * CGFloat(min(max((soc ?? 0) / 100, 0), 1)))
            }
        }
        .frame(height: charging ? 10 : 8)
        .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 1.2), value: soc)
        .accessibilityElement()
        .accessibilityLabel("Battery \(soc.map { "\(Int($0.rounded())) percent" } ?? "unknown")")
    }

    private func chargingDetails(_ c: ChargeStatus) -> some View {
        HStack {
            if c.charging {
                Text(c.minutesRemaining.map { "\(Fmt.minutes($0)) to full" } ?? "Charging")
                    .font(VFont.bodySmall).foregroundStyle(VC.textSoft)
                Spacer()
                Text(String(format: "%.1f kW", c.powerKw)).font(VFont.semibold(13)).foregroundStyle(VC.green)
            } else {
                Text("Plugged in, not charging").font(VFont.bodySmall).foregroundStyle(VC.textSoft)
                Spacer()
                if (model.socPercent ?? 0) >= 99.5 {
                    Text("Full").font(VFont.semibold(13)).foregroundStyle(VC.green)
                }
            }
        }
    }

    // MARK: Alerts

    private func alertList(_ alerts: [CarAlert]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(alerts) { alert in
                HStack(alignment: .top, spacing: 10) {
                    Circle().fill(alert.act ? VC.red : VC.amber).frame(width: 7, height: 7).padding(.top, 6)
                    Text(alert.text).font(VFont.bodyMedium).foregroundStyle(alert.act ? VC.red : VC.amberText)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill((alerts.contains { $0.act } ? VC.red : VC.amber).opacity(0.08))
        )
    }

    // MARK: Status grid

    private func statusGrid(_ s: VehicleSnapshot) -> some View {
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return LazyVGrid(columns: columns, spacing: 10) {
            tile("Locks", s.locked ? "Locked" : "Unlocked", icon: s.locked ? "lock.fill" : "lock.open.fill", warn: !s.locked && !s.isDriving)
            tile("Doors", openParts(s), icon: "car.side", warn: s.anythingOpen)
            tile("Windows", s.anyWindowOpen ? openWindows(s) : "Closed", icon: "window.vertical.closed", warn: s.anyWindowOpen && !s.isDriving)
            tile("Lights", s.lightsOn ? "On" : "Off", icon: "headlight.low.beam", warn: s.lightsOn && !s.isDriving)
            tile("Tyres", tyreText(s.tyres), icon: "circle.circle", warn: (s.tyres?.all.min() ?? 99) < 28)
            tile("12 V battery", s.auxVolts.map { String(format: "%.1f V", $0) } ?? "–", icon: "minus.plus.batteryblock", warn: (s.auxVolts ?? 13) < 11.8)
            tile("Cabin", s.interiorTempC.map { "\($0)°" } ?? "–", icon: "thermometer.medium", warn: false)
            tile("Outside", s.exteriorTempC.map { "\($0)°" } ?? "–", icon: "sun.max", warn: false)
        }
    }

    private func tile(_ title: String, _ value: String, icon: String, warn: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 13)).foregroundStyle(warn ? VC.amber : VC.gold)
                Text(title.uppercased()).font(VFont.labelSmall).foregroundStyle(VC.dim)
            }
            Text(value)
                .font(VFont.semibold(16))
                .foregroundStyle(warn ? VC.amberText : VC.text)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 78, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(VC.surface))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(VC.border, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    private func openParts(_ s: VehicleSnapshot) -> String {
        var parts: [String] = []
        // India is right-hand drive: the protocol's driver door is the front right.
        if s.driverDoorOpen { parts.append("Front right") }
        if s.passengerDoorOpen { parts.append("Front left") }
        if s.rearLeftDoorOpen { parts.append("Rear left") }
        if s.rearRightDoorOpen { parts.append("Rear right") }
        if s.bootOpen { parts.append("Boot") }
        if s.bonnetOpen { parts.append("Bonnet") }
        return parts.isEmpty ? "All closed" : parts.joined(separator: ", ") + " open"
    }

    private func openWindows(_ s: VehicleSnapshot) -> String {
        var parts: [String] = []
        if s.driverWindowOpen == true { parts.append("Front right") }
        if s.passengerWindowOpen == true { parts.append("Front left") }
        if s.rearLeftWindowOpen == true { parts.append("Rear left") }
        if s.rearRightWindowOpen == true { parts.append("Rear right") }
        return parts.isEmpty ? "Open" : parts.joined(separator: ", ") + " open"
    }

    private func tyreText(_ t: Tyres?) -> String {
        guard let t, let lo = t.all.min(), let hi = t.all.max() else { return "–" }
        return lo.rounded() == hi.rounded() ? "\(Int(lo.rounded())) psi" : "\(Int(lo.rounded()))–\(Int(hi.rounded())) psi"
    }

    private func footer(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let t = model.reading?.snapshot.statusTime, t > 0 {
                Text("Car reported at \(Fmt.when(Date(timeIntervalSince1970: TimeInterval(t)), now: now)). Pull down to refresh.")
            }
            Text("Lock, unlock and AC come in the next version.")
        }
        .font(VFont.bodySmall)
        .foregroundStyle(VC.dim)
        .padding(.top, 4)
    }
}

/// One thing that needs a look: red = act now, amber = check soon.
struct CarAlert: Identifiable {
    let id: String
    let act: Bool
    let text: String

    static func of(snapshot s: VehicleSnapshot, charge: ChargeStatus?, soc: Double?) -> [CarAlert] {
        var out: [CarAlert] = []
        let parked = !s.isDriving
        if s.anythingOpen { out.append(CarAlert(id: "open", act: true, text: "Something is open: doors, boot or bonnet")) }
        if parked, !s.locked { out.append(CarAlert(id: "unlocked", act: true, text: "Parked and unlocked")) }
        if parked, s.anyWindowOpen { out.append(CarAlert(id: "windows", act: true, text: "A window is open while parked")) }
        if let soc, soc < 15, charge?.pluggedIn != true {
            out.append(CarAlert(id: "low", act: true, text: "Battery \(Int(soc.rounded())) %, not plugged in"))
        }
        if let t = s.tyres, let lo = t.all.min(), lo < 28 {
            out.append(CarAlert(id: "tyre", act: false, text: "Lowest tyre \(String(format: "%.0f", lo)) psi · top up"))
        } else if s.activeAlerts.contains(4) {
            out.append(CarAlert(id: "tyre", act: false, text: "The car flags tyre pressure"))
        }
        if let v = s.auxVolts, v < 11.8 {
            out.append(CarAlert(id: "aux", act: false, text: "12 V battery weak (\(String(format: "%.1f", v)) V) · a drive usually tops it up"))
        }
        if parked, s.dippedBeam || s.mainBeam {
            out.append(CarAlert(id: "lights", act: false, text: "Headlights on while parked"))
        }
        return out
    }
}
