import Foundation

public struct IndicatorColor: Equatable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let opacity: Double

    public init(red: Double, green: Double, blue: Double, opacity: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.opacity = opacity
    }

    public static func transition(pH: Double, range: ClosedRange<Double>,
                                  from low: Self, to high: Self) -> Self {
        if pH <= range.lowerBound { return low }
        if pH >= range.upperBound { return high }
        let position = (pH - range.lowerBound) / (range.upperBound - range.lowerBound)
        let mix = position * position * (3 - 2 * position)
        let start = low.okLab
        let end = high.okLab
        func blend(_ a: Double, _ b: Double) -> Double { a + (b - a) * mix }

        let l = blend(start.l, end.l), a = blend(start.a, end.a), b = blend(start.b, end.b)
        let lp = l + 0.3963377774 * a + 0.2158037573 * b
        let mp = l - 0.1055613458 * a - 0.0638541728 * b
        let sp = l - 0.0894841775 * a - 1.2914855480 * b
        let ll = lp * lp * lp, mm = mp * mp * mp, ss = sp * sp * sp
        func srgb(_ linear: Double) -> Double {
            let value = min(max(linear, 0), 1)
            return value <= 0.0031308 ? 12.92 * value : 1.055 * pow(value, 1 / 2.4) - 0.055
        }
        return Self(red: srgb(4.0767416621 * ll - 3.3077115913 * mm + 0.2309699292 * ss),
                    green: srgb(-1.2684380046 * ll + 2.6097574011 * mm - 0.3413193965 * ss),
                    blue: srgb(-0.0041960863 * ll - 0.7034186147 * mm + 1.7076147010 * ss),
                    opacity: blend(low.opacity, high.opacity))
    }

    // Linear sRGB matrices from Björn Ottosson, https://bottosson.github.io/posts/oklab/.
    private var okLab: (l: Double, a: Double, b: Double) {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let r = linear(red), g = linear(green), b = linear(blue)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }
}
