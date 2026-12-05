// Ported from volta-android (core/ismart/Models.kt, app/data/ismart/CarIdentity.kt).

import Foundation

public struct Vehicle: Codable, Equatable, Sendable {
    public let vin: String
    public let series: String?
    public let model: String?
    public let colorName: String?
    public let isSubAccount: Bool
}

public struct Tyres: Codable, Equatable, Sendable {
    public let frontLeft: Double
    public let frontRight: Double
    public let rearLeft: Double
    public let rearRight: Double

    public var all: [Double] { [frontLeft, frontRight, rearLeft, rearRight] }
}

/// Full status in real units. India is right-hand drive: the protocol's driver door is the front-right door.
public struct VehicleSnapshot: Codable, Equatable, Sendable {
    public var statusTime: Int
    public var socPercent: Int?
    public var rangeKm: Double?
    public var odometerKm: Double?
    public var locked: Bool
    public var driverDoorOpen: Bool
    public var passengerDoorOpen: Bool
    public var rearLeftDoorOpen: Bool
    public var rearRightDoorOpen: Bool
    public var bootOpen: Bool
    public var bonnetOpen: Bool
    public var anyWindowOpen: Bool
    public var lightsOn: Bool
    public var climateRunning: Bool
    public var interiorTempC: Int?
    public var exteriorTempC: Int?
    public var auxVolts: Double?
    public var tyres: Tyres?
    public var journeyId: Int
    public var journeyDistanceRaw: Int
    public var latitude: Double?
    public var longitude: Double?
    public var altitudeM: Int?
    public var gpsTime: Int?
    public var activeAlerts: [Int]
    public var powerMode: Int
    public var engineStatus: Int
    public var speedKmh: Double?
    public var driverWindowOpen: Bool?
    public var passengerWindowOpen: Bool?
    public var rearLeftWindowOpen: Bool?
    public var rearRightWindowOpen: Bool?
    public var sunroofOpen: Bool?
    public var sideLights: Bool
    public var dippedBeam: Bool
    public var mainBeam: Bool
    public var handBrakeOn: Bool?
    public var headingDeg: Int?

    public var anyDoorOpen: Bool {
        driverDoorOpen || passengerDoorOpen || rearLeftDoorOpen || rearRightDoorOpen
    }

    /// Doors, boot or bonnet.
    public var anythingOpen: Bool { anyDoorOpen || bootOpen || bonnetOpen }

    /// Moving or switched on, from the car's own signals. The handbrake alone is not trusted.
    public var isDriving: Bool {
        if powerMode == 0, engineStatus == 0 { return false }
        let still = (speedKmh ?? 0) < 3
        if still, climateRunning { return false }
        if still, handBrakeOn == true { return false }
        return true
    }

    public static func fromStatus(_ f: Tap.StatusFrame) -> VehicleSnapshot {
        let b = f.basic
        var driverWindow = b.driverWindow == true
        // MG India sometimes reports a stale driver-window bit on a fully closed, locked car.
        if driverWindow, b.locked, !(
            b.driverDoor || b.passengerDoor || b.rearLeftDoor || b.rearRightDoor || b.boot || b.bonnet ||
                b.passengerWindow == true || b.rearLeftWindow == true || b.rearRightWindow == true
        ) {
            driverWindow = false
        }
        let tyres = TyreScale.psi([b.tyreFrontLeft, b.tyreFrontRight, b.tyreRearLeft, b.tyreRearRight])
        let hasFix = f.position.gpsStatus >= 2
        var tyreSet: Tyres?
        if let fl = tyres[0], let fr = tyres[1], let rl = tyres[2], let rr = tyres[3] {
            tyreSet = Tyres(frontLeft: fl, frontRight: fr, rearLeft: rl, rearRight: rr)
        }
        return VehicleSnapshot(
            statusTime: f.statusTime,
            socPercent: (0...100).contains(b.fuelLevelPrc) ? b.fuelLevelPrc : nil,
            rangeKm: Double(b.fuelRange) / 10,
            odometerKm: Double(b.mileage) / 10,
            locked: b.locked,
            driverDoorOpen: b.driverDoor,
            passengerDoorOpen: b.passengerDoor,
            rearLeftDoorOpen: b.rearLeftDoor,
            rearRightDoorOpen: b.rearRightDoor,
            bootOpen: b.boot,
            bonnetOpen: b.bonnet,
            anyWindowOpen: driverWindow || b.passengerWindow == true || b.rearLeftWindow == true || b.rearRightWindow == true,
            lightsOn: b.sideLights || b.dippedBeam || b.mainBeam,
            climateRunning: (2...3).contains(b.remoteClimate),
            interiorTempC: (-60...90).contains(b.interiorTemp) ? b.interiorTemp : nil,
            exteriorTempC: (-60...90).contains(b.exteriorTemp) ? b.exteriorTemp : nil,
            auxVolts: Double(b.batteryVoltage) / 10,
            tyres: tyreSet,
            journeyId: b.journeyId,
            journeyDistanceRaw: b.journeyDistance,
            latitude: hasFix ? Double(f.position.latitudeMicro) / 1e6 : nil,
            longitude: hasFix ? Double(f.position.longitudeMicro) / 1e6 : nil,
            altitudeM: hasFix ? f.position.altitudeM : nil,
            gpsTime: f.position.timeSeconds > 0 ? f.position.timeSeconds : nil,
            activeAlerts: f.alerts.filter { $0.value != 0 }.map(\.code),
            powerMode: b.powerMode,
            engineStatus: b.engineStatus,
            speedKmh: f.position.speedTenths >= 0 ? Double(f.position.speedTenths) / 10 : nil,
            driverWindowOpen: b.driverWindow == nil ? nil : driverWindow,
            passengerWindowOpen: b.passengerWindow,
            rearLeftWindowOpen: b.rearLeftWindow,
            rearRightWindowOpen: b.rearRightWindow,
            sunroofOpen: b.sunroof,
            sideLights: b.sideLights,
            dippedBeam: b.dippedBeam,
            mainBeam: b.mainBeam,
            handBrakeOn: b.handBrake,
            headingDeg: hasFix ? f.position.heading : nil
        )
    }
}

/// EV charging frame in real units.
public struct ChargeStatus: Codable, Equatable, Sendable {
    public var statusTime: Int
    public var charging: Bool
    public var pluggedIn: Bool
    public var socPercent: Double?
    public var rangeKm: Double
    public var batteryEnergyKwh: Double
    public var voltageV: Double
    public var currentA: Double
    public var minutesRemaining: Int?
    public var odometerKm: Double
    public var distanceSinceChargeKm: Double?
    public var energySinceChargeKwh: Double?
    public var chargingType: Int
    public var startedAt: Int?
    public var endedAt: Int?
    public var kmToday: Double?
    public var kwhToday: Double?

    /// Instantaneous charging power in kW (voltage × current), 0 when idle.
    public var powerKw: Double { charging ? voltageV * currentA / 1000 : 0 }

    public static func from(_ f: Tap.ChargeFrame) -> ChargeStatus {
        ChargeStatus(
            statusTime: f.statusTime,
            charging: f.charging,
            pluggedIn: f.gunConnected,
            socPercent: f.powerLevelPrc.flatMap { (0...1000).contains($0) ? Double($0) / 10 : nil },
            rangeKm: Double(f.fuelRange) / 10,
            batteryEnergyKwh: Double(f.realtimePower) / 10,
            voltageV: Double(f.voltage) * 0.25,
            currentA: 1000 - Double(f.current) * 0.05,
            minutesRemaining: f.timeLevelPrc.flatMap { $0 == 0xFFFF ? nil : $0 },
            odometerKm: Double(f.mileage) / 10,
            distanceSinceChargeKm: f.mileageSinceCharge.map { Double($0) / 10 },
            energySinceChargeKwh: f.powerUsageSinceCharge.map { Double($0) / 10 },
            chargingType: f.chargingType,
            startedAt: f.startTime.flatMap { $0 > 0 ? $0 : nil },
            endedAt: f.endTime.flatMap { $0 > 0 ? $0 : nil },
            kmToday: f.mileageOfDay.map { Double($0) / 10 },
            kwhToday: f.powerUsageOfDay.map { Double($0) / 10 }
        )
    }
}

/// Remote commands (type + params).
public enum RemoteCommand: String, CaseIterable, Sendable {
    case lock, unlock, climateOn, climateOff, findMyCar, openBoot, windowsOpen, windowsClose

    public var label: String {
        switch self {
        case .lock: "Lock"
        case .unlock: "Unlock"
        case .climateOn: "AC on"
        case .climateOff: "AC off"
        case .findMyCar: "Find my car"
        case .openBoot: "Open boot"
        case .windowsOpen: "Open windows"
        case .windowsClose: "Close windows"
        }
    }

    public var type: Int {
        switch self {
        case .lock: 1
        case .unlock, .openBoot: 2
        case .windowsOpen, .windowsClose: 3
        case .climateOn, .climateOff: 6
        case .findMyCar: 0
        }
    }

    public var params: [(Int, Int)] {
        switch self {
        case .lock: []
        case .unlock: [(4, 0), (5, 0), (6, 0), (7, 3), (255, 0)]
        case .climateOn: [(19, 3), (20, 3), (255, 0)]
        case .climateOff: [(19, 0), (20, 0), (255, 0)]
        case .findMyCar: [(1, 1), (2, 1), (3, 1), (255, 0)]
        case .openBoot: [(4, 0), (5, 0), (6, 0), (7, 2), (255, 0)]
        // Params 9–12 pick the windows (the two front ones), 13 = 3 open / 0 close.
        case .windowsOpen: [(8, 0), (9, 1), (10, 1), (11, 0), (12, 0), (13, 3)]
        case .windowsClose: [(8, 0), (9, 1), (10, 1), (11, 0), (12, 0), (13, 0)]
        }
    }
}

/// Tyre pressures arrive as one raw number per wheel, scaled differently by car: the Windsor counts in 0.2 psi
/// steps; SAIC cars (ZS EV and others) in 0.04 bar steps. When every wheel reads under 100, it's the bar scale.
enum TyreScale {
    static func psi(_ raws: [Int?]) -> [Double?] {
        let valid: [Int?] = raws.map { raw in raw.flatMap { (1...255).contains($0) ? $0 : nil } }
        let present = valid.compactMap { $0 }
        let barScale = !present.isEmpty && present.allSatisfy { $0 <= 99 }
        return valid.map { raw in
            raw.map { value in
                let psi = barScale ? Double(value) * 0.04 * 14.5038 : Double(value) * 0.2
                return (psi * 10).rounded() / 10
            }
        }
    }
}

/// Which MG the account's car is, from MG's model name and series.
public enum CarModel: String, CaseIterable, Sendable {
    case windsor, comet, zsEv, m9, cyberster, tomahawk, other

    public var label: String? {
        switch self {
        case .windsor: "Windsor"
        case .comet: "Comet EV"
        case .zsEv: "ZS EV"
        case .m9: "M9"
        case .cyberster: "Cyberster"
        case .tomahawk: "Hector Tomahawk EV"
        case .other: nil
        }
    }

    /// The pack MG India sells, in kWh; nil when it is learned or unknown.
    public var packKwh: Double? {
        switch self {
        case .comet: 17.3
        case .zsEv: 50.3
        case .m9: 90
        case .cyberster: 77
        default: nil
        }
    }

    /// Only the Windsor reports pack energy that can be trusted.
    public var reportsPackEnergy: Bool { self == .windsor }

    private var pattern: String? {
        switch self {
        case .windsor: #"windsor|\bEQ100\b"#
        case .comet: #"comet|\bEC32\b|\bE230\b|\b(?:excite|exclusive)\s*fc\b|^\s*(?:play|plush|pace)\b"#
        case .zsEv: #"^(?!.*astor).*(?:\bzs\b|\bexcite\s*pro\b|\bexclusive\s*(?:plus|\+))"#
        case .m9: #"\bm9\b"#
        case .cyberster: #"cyberster"#
        case .tomahawk: #"tomahawk"#
        case .other: nil
        }
    }

    static func matches(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    public static func of(_ text: String) -> CarModel {
        for model in allCases {
            if let p = model.pattern, matches(p, text) { return model }
        }
        if matches(#"^\s*(?:(?:exclusive|essence)\s*pro|essence)\b"#, text) { return .windsor }
        return .other
    }
}

/// The car's model and the name shown for it.
public struct CarIdentity: Equatable, Sendable {
    public let model: CarModel
    public let displayName: String

    public static func of(_ vehicle: Vehicle?) -> CarIdentity {
        guard let vehicle else { return CarIdentity(model: .other, displayName: "Your MG") }
        let raw = [vehicle.model, vehicle.series].compactMap { $0 }.joined(separator: " ")
        return named(raw)
    }

    public static func named(_ raw: String) -> CarIdentity {
        let model = CarModel.of(raw)
        if model == .windsor, CarModel.matches(#"\bpro\b"#, raw) {
            return CarIdentity(model: model, displayName: "Windsor Pro")
        }
        if let label = model.label { return CarIdentity(model: model, displayName: label) }
        var name = raw.trimmingCharacters(in: .whitespaces)
        if name.lowercased().hasPrefix("mg ") { name = String(name.dropFirst(3)) }
        return CarIdentity(model: model, displayName: name.isEmpty ? "Your MG" : name)
    }
}
