import Foundation

/// User-configurable spend caps (USD). 0 means "no cap". A per-session cap pauses a single runaway
/// agent; the fleet cap pauses everything when total local spend crosses the line. Read fresh from
/// UserDefaults on each cost update so changes take effect immediately.
enum CostCapSettings {
    static let perSessionCapKey = "costCapPerSessionUSD"
    static let fleetCapKey = "costCapFleetUSD"

    static var perSessionCapUSD: Double { UserDefaults.standard.double(forKey: perSessionCapKey) }
    static var fleetCapUSD: Double { UserDefaults.standard.double(forKey: fleetCapKey) }
}
