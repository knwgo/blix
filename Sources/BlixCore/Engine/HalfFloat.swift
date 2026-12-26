import Foundation

/// Cross-architecture IEEE-754 binary16 (half-precision float) codec.
///
/// Swift's standard library omits `Float16` on `macOS x86_64` (SE-0277), so CPU-side
/// `rgba16Float` pixel readback/packing in `BlixCore` and tests uses `HalfFloat` for
/// bit-exact parity across both Apple silicon (`arm64`) and Intel (`x86_64`) Macs.
public enum HalfFloat {
    /// Converts an IEEE-754 binary16 bit pattern (`UInt16`) to `Float`.
    @inline(__always)
    public static func toFloat(_ bits: UInt16) -> Float {
        let sign = UInt32(bits & 0x8000) << 16
        let exp = UInt32((bits >> 10) & 0x1F)
        let mant = UInt32(bits & 0x03FF)

        if exp == 0 {
            if mant == 0 {
                return Float(bitPattern: sign)
            }
            let val = Float(mant) * 0x1.0p-24
            return (sign != 0) ? -val : val
        }

        if exp == 31 {
            if mant == 0 {
                return Float(bitPattern: sign | 0x7F80_0000)
            }
            return Float(bitPattern: sign | 0x7FC0_0000 | (mant << 13))
        }

        return Float(bitPattern: sign | ((exp + 112) << 23) | (mant << 13))
    }

    /// Converts an IEEE-754 binary16 bit pattern (`UInt16`) to `Double`.
    @inline(__always)
    public static func toDouble(_ bits: UInt16) -> Double {
        Double(toFloat(bits))
    }

    /// Converts a `Float` to an IEEE-754 binary16 bit pattern (`UInt16`) using round-to-nearest-even.
    @inline(__always)
    public static func toBits(_ value: Float) -> UInt16 {
        let fBits = value.bitPattern
        let sign = UInt16((fBits >> 16) & 0x8000)
        let fExp = Int((fBits >> 23) & 0xFF)
        let fMant = fBits & 0x007F_FFFF

        if fExp == 0xFF {
            if fMant == 0 {
                return sign | 0x7C00
            }
            let qMant = UInt16((fMant >> 13) & 0x03FF)
            return sign | 0x7E00 | (qMant == 0 ? 1 : qMant)
        }

        let hExp = fExp - 112
        if hExp >= 31 {
            return sign | 0x7C00
        }

        if hExp <= 0 {
            if hExp < -10 {
                return sign
            }
            let sig: UInt32 = fMant | 0x0080_0000
            let shift = 14 - hExp
            let halfBit: UInt32 = 1 << (shift - 1)
            let remMask: UInt32 = (halfBit << 1) - 1
            var hMant = sig >> shift
            let rem = sig & remMask
            if rem > halfBit || (rem == halfBit && (hMant & 1) != 0) {
                hMant += 1
            }
            return sign | UInt16(hMant)
        }

        var hMant = fMant >> 13
        let rem = fMant & 0x1FFF
        if rem > 0x1000 || (rem == 0x1000 && (hMant & 1) != 0) {
            hMant += 1
        }
        if hMant >= 0x0400 {
            return sign | UInt16((hExp + 1) << 10)
        }
        return sign | UInt16(hExp << 10) | UInt16(hMant)
    }

    /// Convenience overload converting a `Double` (or floating-point literal) to binary16 bits.
    @inline(__always)
    public static func toBits(_ value: Double) -> UInt16 {
        toBits(Float(value))
    }
}
