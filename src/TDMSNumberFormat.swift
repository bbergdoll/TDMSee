import Foundation

/// How many digits a channel's numbers are shown with. Worked out once from all the loaded
/// samples, so a column's decimal points line up and its digits don't change on scrolling.
///
/// A column gets the decimals its values need, up to the 15 significant digits a double
/// reliably holds (9 for a 32-bit float). When that takes more than six, it leaves out the
/// ones far below the steps between its samples: those are noise from a calculation or a
/// scale.
struct TDMSNumberFormat: Hashable, Sendable {
    /// UserDefaults key for showing the digits below the steps as well.
    static let fullPrecisionKey = "tdms.numbers.fullPrecision"

    /// Decimals that show every sample in full.
    private var fullDecimals = 6
    /// Decimals that tell neighbouring samples apart, with two to spare.
    private var stepDecimals = 6
    /// Decimals beyond which a double, or a 32-bit float, holds nothing.
    private var decimalLimit = 14
    /// Set when the column is in scientific notation: the exponent of its largest value.
    private var exponent: Int?
    /// Whether the samples are 32-bit floats, widened to doubles when read.
    private var isFloat32 = false

    init() {}

    init(values: [Double], dataType: TDMSDataType) {
        var largest = 0.0
        var allWhole = true
        var allFloat32 = dataType == .float32
        for value in values where value.isFinite {
            largest = max(largest, abs(value))
            if allWhole, value != value.rounded() { allWhole = false }
            // A scaled channel is declared as what it stored, not what the scale made.
            if allFloat32, Double(Float(value)) != value { allFloat32 = false }
        }
        isFloat32 = allFloat32
        guard largest > 0 else {
            (fullDecimals, stepDecimals) = (0, 0)
            return
        }

        let magnitude = Self.exponent(of: largest)
        decimalLimit = (allFloat32 ? 8 : 14) - magnitude
        if magnitude < -4 || (allWhole ? magnitude > 20 : magnitude > 14) {
            exponent = magnitude
        }
        // Powers of ten run out near the smallest doubles.
        guard magnitude > -280 else {
            (fullDecimals, stepDecimals) = (decimalLimit, decimalLimit)
            return
        }

        if exponent != nil || !allWhole {
            fullDecimals = Self.fullDecimals(of: values, from: exponent.map { -$0 } ?? 0,
                                             limit: decimalLimit, isFloat32: allFloat32)
        } else {
            fullDecimals = 0
        }
        // Six significant digits at least, however large the steps. Samples that are all
        // the same say nothing about noise, so they keep all of their digits.
        stepDecimals = max(Self.stepDecimals(of: values, largest: largest) ?? fullDecimals, 5 - magnitude)
    }

    /// The fewest decimals, starting at `first`, that every sample survives.
    private static func fullDecimals(of values: [Double], from first: Int, limit: Int, isFloat32: Bool) -> Int {
        var decimals = first
        var power = pow(10, Double(abs(decimals)))
        for value in values where value.isFinite {
            while decimals < limit, !survives(value, decimals: decimals, power: power, isFloat32: isFloat32) {
                decimals += 1
                power = pow(10, Double(abs(decimals)))
            }
            if decimals >= limit { break }
        }
        return decimals
    }

    /// The text of one of the samples.
    func text(for value: Double, fullPrecision: Bool = false) -> String {
        let showsAll = fullPrecision || (exponent == nil && fullDecimals <= 6)
        return text(for: value, decimals: showsAll ? fullDecimals : min(fullDecimals, stepDecimals))
    }

    /// The text of a number worked out from the samples, such as a mean or a value between
    /// two of them. It can need decimals that the samples don't.
    func derivedText(for value: Double, fullPrecision: Bool = false) -> String {
        text(for: value, decimals: min(fullPrecision ? decimalLimit : stepDecimals, decimalLimit))
    }

    /// A sample with every digit it is stored with, when `text` leaves some out.
    func storedText(for value: Double, shownAs text: String) -> String? {
        guard value.isFinite, let shown = Double(text) else { return nil }
        if isFloat32 {
            return Float(shown) == Float(value) ? nil : String(Float(value))
        }
        return shown == value ? nil : String(value)
    }

    private func text(for value: Double, decimals: Int) -> String {
        guard value.isFinite else { return String(value) }
        let text: String
        if let exponent {
            // The largest value gets these decimals; the others get as many digits.
            text = String(format: "%.*e", max(0, decimals + exponent), value)
        } else {
            text = String(format: "%.*f", max(0, decimals), value)
        }
        // A small negative number can round to "-0.00".
        return text.hasPrefix("-") && Double(text) == 0 ? String(text.dropFirst()) : text
    }

    /// The exponent of `value` in scientific notation.
    private static func exponent(of value: Double) -> Int {
        Int(floor(log10(value) + 1e-12))
    }

    /// Whether `value` is still the same number after rounding to `decimals`, to 15
    /// significant digits or as a 32-bit float. `power` is ten to the size of `decimals`.
    private static func survives(_ value: Double, decimals: Int, power: Double, isFloat32: Bool) -> Bool {
        let rounded = decimals >= 0 ? (value * power).rounded() / power : (value / power).rounded() * power
        return isFloat32 ? Float(rounded) == Float(value) : abs(rounded - value) <= abs(value) * 1e-15
    }

    /// Two decimals more than it takes to show the smaller steps between neighbouring
    /// samples, or nil when they are all the same. A tenth of the steps may be smaller:
    /// with enough samples, some pair is always nearly equal by chance.
    private static func stepDecimals(of values: [Double], largest: Double) -> Int? {
        // The number of steps whose first digit is at each decimal, offset by 400.
        var counts = [Int](repeating: 0, count: 800)
        var total = 0
        let noise = largest * 2e-15
        for index in values.indices.dropFirst() {
            let step = abs(values[index] - values[index - 1])
            guard step > noise, step.isFinite else { continue }
            counts[400 + Int(ceil(-log10(step) - 1e-6))] += 1
            total += 1
        }
        guard total > 0 else { return nil }
        var smaller = 0
        for index in counts.indices.reversed() {
            smaller += counts[index]
            if smaller * 10 >= total { return index - 400 + 2 }
        }
        return nil
    }
}
