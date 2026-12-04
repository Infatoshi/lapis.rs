import Foundation
import SwiftUI

/// Native SwiftUI `Shape` backed by a spec-compliant SVG path parser (`M/m/L/l/H/h/V/v/C/c/S/s/Q/q/T/t/A/a/Z/z`).
struct SVGPathShape: Shape, Sendable {
    enum Segment: Sendable, Equatable {
        case move(CGPoint)
        case line(CGPoint)
        case quad(to: CGPoint, control: CGPoint)
        case cubic(to: CGPoint, control1: CGPoint, control2: CGPoint)
        case close
    }

    private let segments: [Segment]
    private let viewBox: CGRect?

    init(pathData: String, viewBox: CGRect? = nil) {
        self.segments = Self.parse(pathData)
        self.viewBox = viewBox
    }

    func path(in rect: CGRect) -> Path {
        var raw = Path()
        for seg in segments {
            switch seg {
            case .move(let p):
                raw.move(to: p)
            case .line(let p):
                raw.addLine(to: p)
            case .quad(let to, let control):
                raw.addQuadCurve(to: to, control: control)
            case .cubic(let to, let c1, let c2):
                raw.addCurve(to: to, control1: c1, control2: c2)
            case .close:
                raw.closeSubpath()
            }
        }

        let sourceBox = viewBox ?? raw.boundingRect
        guard sourceBox.width > 0, sourceBox.height > 0, rect.width > 0, rect.height > 0 else {
            return raw
        }

        let scale = min(rect.width / sourceBox.width, rect.height / sourceBox.height)
        let tx = rect.midX - sourceBox.midX * scale
        let ty = rect.midY - sourceBox.midY * scale
        let transform = CGAffineTransform(translationX: tx, y: ty).scaledBy(x: scale, y: scale)
        return raw.applying(transform)
    }

    // MARK: - SVG Path Parser

    private static func parse(_ d: String) -> [Segment] {
        var scanner = SVGScanner(d)
        var out: [Segment] = []

        var current = CGPoint.zero
        var subpathStart = CGPoint.zero
        var lastCubicControl: CGPoint?
        var lastQuadControl: CGPoint?
        var activeCommand: Character?

        while true {
            scanner.skipSeparators()
            if scanner.isAtEnd { break }

            if let cmd = scanner.peekCommand() {
                scanner.advance()
                activeCommand = cmd
                if cmd == "Z" || cmd == "z" {
                    out.append(.close)
                    current = subpathStart
                    lastCubicControl = nil
                    lastQuadControl = nil
                    activeCommand = nil
                    continue
                }
            } else if activeCommand == nil {
                break
            }

            guard let cmd = activeCommand else { break }

            switch cmd {
            case "M", "m":
                guard let x = scanner.nextNumber(), let y = scanner.nextNumber() else { break }
                let next = cmd == "m" ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                out.append(.move(next))
                current = next
                subpathStart = next
                lastCubicControl = nil
                lastQuadControl = nil
                // Subsequent coordinate pairs after M/m are implicit L/l per SVG spec.
                activeCommand = (cmd == "m") ? "l" : "L"

            case "L", "l":
                guard let x = scanner.nextNumber(), let y = scanner.nextNumber() else { break }
                let next = cmd == "l" ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                out.append(.line(next))
                current = next
                lastCubicControl = nil
                lastQuadControl = nil

            case "H", "h":
                guard let x = scanner.nextNumber() else { break }
                let nextX = cmd == "h" ? current.x + x : x
                let next = CGPoint(x: nextX, y: current.y)
                out.append(.line(next))
                current = next
                lastCubicControl = nil
                lastQuadControl = nil

            case "V", "v":
                guard let y = scanner.nextNumber() else { break }
                let nextY = cmd == "v" ? current.y + y : y
                let next = CGPoint(x: current.x, y: nextY)
                out.append(.line(next))
                current = next
                lastCubicControl = nil
                lastQuadControl = nil

            case "C", "c":
                guard let x1 = scanner.nextNumber(),
                      let y1 = scanner.nextNumber(),
                      let x2 = scanner.nextNumber(),
                      let y2 = scanner.nextNumber(),
                      let x = scanner.nextNumber(),
                      let y = scanner.nextNumber()
                else { break }
                let isRel = cmd == "c"
                let c1 = isRel ? CGPoint(x: current.x + x1, y: current.y + y1) : CGPoint(x: x1, y: y1)
                let c2 = isRel ? CGPoint(x: current.x + x2, y: current.y + y2) : CGPoint(x: x2, y: y2)
                let to = isRel ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                out.append(.cubic(to: to, control1: c1, control2: c2))
                current = to
                lastCubicControl = c2
                lastQuadControl = nil

            case "S", "s":
                guard let x2 = scanner.nextNumber(),
                      let y2 = scanner.nextNumber(),
                      let x = scanner.nextNumber(),
                      let y = scanner.nextNumber()
                else { break }
                let isRel = cmd == "s"
                let c1: CGPoint = if let prev = lastCubicControl {
                    CGPoint(x: 2 * current.x - prev.x, y: 2 * current.y - prev.y)
                } else {
                    current
                }
                let c2 = isRel ? CGPoint(x: current.x + x2, y: current.y + y2) : CGPoint(x: x2, y: y2)
                let to = isRel ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                out.append(.cubic(to: to, control1: c1, control2: c2))
                current = to
                lastCubicControl = c2
                lastQuadControl = nil

            case "Q", "q":
                guard let x1 = scanner.nextNumber(),
                      let y1 = scanner.nextNumber(),
                      let x = scanner.nextNumber(),
                      let y = scanner.nextNumber()
                else { break }
                let isRel = cmd == "q"
                let ctrl = isRel ? CGPoint(x: current.x + x1, y: current.y + y1) : CGPoint(x: x1, y: y1)
                let to = isRel ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                out.append(.quad(to: to, control: ctrl))
                current = to
                lastQuadControl = ctrl
                lastCubicControl = nil

            case "T", "t":
                guard let x = scanner.nextNumber(), let y = scanner.nextNumber() else { break }
                let isRel = cmd == "t"
                let ctrl: CGPoint = if let prev = lastQuadControl {
                    CGPoint(x: 2 * current.x - prev.x, y: 2 * current.y - prev.y)
                } else {
                    current
                }
                let to = isRel ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                out.append(.quad(to: to, control: ctrl))
                current = to
                lastQuadControl = ctrl
                lastCubicControl = nil

            case "A", "a":
                guard let rx = scanner.nextNumber(),
                      let ry = scanner.nextNumber(),
                      let xAxisRotation = scanner.nextNumber(),
                      let largeArc = scanner.nextFlag(),
                      let sweep = scanner.nextFlag(),
                      let x = scanner.nextNumber(),
                      let y = scanner.nextNumber()
                else { break }
                let isRel = cmd == "a"
                let to = isRel ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                appendArcSegments(
                    from: current,
                    to: to,
                    rx: rx,
                    ry: ry,
                    xAxisRotationDeg: xAxisRotation,
                    largeArc: largeArc,
                    sweep: sweep,
                    into: &out
                )
                current = to
                lastCubicControl = nil
                lastQuadControl = nil

            default:
                activeCommand = nil
            }
        }

        return out
    }

    private static func appendArcSegments(
        from start: CGPoint,
        to end: CGPoint,
        rx rxIn: Double,
        ry ryIn: Double,
        xAxisRotationDeg: Double,
        largeArc: Bool,
        sweep: Bool,
        into out: inout [Segment]
    ) {
        let x1 = Double(start.x)
        let y1 = Double(start.y)
        let x2 = Double(end.x)
        let y2 = Double(end.y)

        if abs(x1 - x2) < 1e-9 && abs(y1 - y2) < 1e-9 {
            return
        }

        var rx = abs(rxIn)
        var ry = abs(ryIn)
        if rx < 1e-9 || ry < 1e-9 {
            out.append(.line(end))
            return
        }

        let phi = xAxisRotationDeg * .pi / 180.0
        let cosPhi = cos(phi)
        let sinPhi = sin(phi)

        let dx2 = (x1 - x2) * 0.5
        let dy2 = (y1 - y2) * 0.5
        let x1p = cosPhi * dx2 + sinPhi * dy2
        let y1p = -sinPhi * dx2 + cosPhi * dy2

        var rx2 = rx * rx
        var ry2 = ry * ry
        let x1p2 = x1p * x1p
        let y1p2 = y1p * y1p

        let lambda = x1p2 / rx2 + y1p2 / ry2
        if lambda > 1.0 {
            let scale = sqrt(lambda)
            rx *= scale
            ry *= scale
            rx2 = rx * rx
            ry2 = ry * ry
        }

        let num = max(0.0, rx2 * ry2 - rx2 * y1p2 - ry2 * x1p2)
        let den = rx2 * y1p2 + ry2 * x1p2
        let factor = den > 1e-12 ? sqrt(num / den) : 0.0
        let sign = (largeArc == sweep) ? -1.0 : 1.0
        let cxp = sign * factor * (rx * y1p / ry)
        let cyp = sign * factor * -(ry * x1p / rx)

        let cx = cosPhi * cxp - sinPhi * cyp + (x1 + x2) * 0.5
        let cy = sinPhi * cxp + cosPhi * cyp + (y1 + y2) * 0.5

        func vectorAngle(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            let dot = ux * vx + uy * vy
            let len = sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy))
            let ratio = len > 1e-12 ? max(-1.0, min(1.0, dot / len)) : 1.0
            let ang = acos(ratio)
            return (ux * vy - uy * vx) < 0 ? -ang : ang
        }

        let ux = (x1p - cxp) / rx
        let uy = (y1p - cyp) / ry
        let vx = (-x1p - cxp) / rx
        let vy = (-y1p - cyp) / ry

        let theta1 = vectorAngle(1.0, 0.0, ux, uy)
        var dTheta = vectorAngle(ux, uy, vx, vy)
        if !sweep && dTheta > 0 { dTheta -= 2.0 * .pi }
        if sweep && dTheta < 0 { dTheta += 2.0 * .pi }

        let count = max(1, Int(ceil(abs(dTheta) / (.pi * 0.5))))
        let step = dTheta / Double(count)

        func map(_ px: Double, _ py: Double) -> CGPoint {
            CGPoint(
                x: cx + cosPhi * rx * px - sinPhi * ry * py,
                y: cy + sinPhi * rx * px + cosPhi * ry * py
            )
        }

        for i in 0..<count {
            let t1 = theta1 + Double(i) * step
            let t2 = t1 + step
            let alpha = (4.0 / 3.0) * tan((t2 - t1) * 0.25)

            let p1x = cos(t1)
            let p1y = sin(t1)
            let p2x = cos(t2)
            let p2y = sin(t2)

            let c1 = map(p1x - alpha * p1y, p1y + alpha * p1x)
            let c2 = map(p2x + alpha * p2y, p2y - alpha * p2x)
            let dest = (i == count - 1) ? end : map(p2x, p2y)
            out.append(.cubic(to: dest, control1: c1, control2: c2))
        }
    }
}

private struct SVGScanner {
    private let bytes: [UInt8]
    private var idx: Int = 0

    init(_ string: String) {
        self.bytes = Array(string.utf8)
    }

    var isAtEnd: Bool { idx >= bytes.count }

    mutating func skipSeparators() {
        while idx < bytes.count {
            let b = bytes[idx]
            if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x2C { // space, tab, LF, CR, ','
                idx += 1
            } else {
                break
            }
        }
    }

    func peekCommand() -> Character? {
        guard idx < bytes.count else { return nil }
        let b = bytes[idx]
        if (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) {
            if b != 0x45 && b != 0x65 { // not exponent marker
                return Character(UnicodeScalar(b))
            }
        }
        return nil
    }

    mutating func advance() {
        if idx < bytes.count { idx += 1 }
    }

    mutating func nextFlag() -> Bool? {
        skipSeparators()
        guard idx < bytes.count else { return nil }
        let b = bytes[idx]
        if b == 0x30 { // '0'
            idx += 1
            return false
        }
        if b == 0x31 { // '1'
            idx += 1
            return true
        }
        return nil
    }

    mutating func nextNumber() -> Double? {
        skipSeparators()
        guard idx < bytes.count else { return nil }

        let start = idx
        if bytes[idx] == 0x2B || bytes[idx] == 0x2D { // '+' or '-'
            idx += 1
        }

        var hasDigit = false
        while idx < bytes.count && bytes[idx] >= 0x30 && bytes[idx] <= 0x39 {
            hasDigit = true
            idx += 1
        }

        if idx < bytes.count && bytes[idx] == 0x2E { // '.'
            idx += 1
            while idx < bytes.count && bytes[idx] >= 0x30 && bytes[idx] <= 0x39 {
                hasDigit = true
                idx += 1
            }
        }

        guard hasDigit else {
            idx = start
            return nil
        }

        if idx < bytes.count && (bytes[idx] == 0x45 || bytes[idx] == 0x65) { // 'E' or 'e'
            let expStart = idx
            idx += 1
            if idx < bytes.count && (bytes[idx] == 0x2B || bytes[idx] == 0x2D) {
                idx += 1
            }
            var expDigits = false
            while idx < bytes.count && bytes[idx] >= 0x30 && bytes[idx] <= 0x39 {
                expDigits = true
                idx += 1
            }
            if !expDigits {
                idx = expStart
            }
        }

        let slice = String(decoding: bytes[start..<idx], as: UTF8.self)
        return Double(slice)
    }
}

/// Crisp `>_` vector shape for `shell` sessions.
private struct ShellPromptMarkShape: Shape, Sendable {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height)
        let ox = rect.midX - s * 0.5
        let oy = rect.midY - s * 0.5
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * s, y: oy + y * s)
        }

        var p = Path()
        p.move(to: pt(0.18, 0.27))
        p.addLine(to: pt(0.47, 0.50))
        p.addLine(to: pt(0.18, 0.73))
        p.move(to: pt(0.52, 0.73))
        p.addLine(to: pt(0.84, 0.73))
        return p
    }
}

/// Renders the exact vector harness glyph from `AgentMark.qml` (plus crisp `>_` for `shell`) at retina sharpness.
struct HarnessMark: View {
    let harness: String
    var size: CGFloat = 14
    var tint: Color = LapisTheme.textSecondary

    private struct GlyphSpec: Sendable {
        let viewBox: CGRect
        let path: String
    }

    private static let glyphs: [String: GlyphSpec] = [
        "codex": GlyphSpec(
            viewBox: CGRect(x: 0.0, y: 0.0, width: 20.0, height: 20.0),
            path: "M11.248 18.25q-.825 0-1.568-.314a4.3 4.3 0 0 1-1.32-.874 4 4 0 0 1-1.304.214 4 4 0 0 1-2.046-.544 4.27 4.27 0 0 1-1.518-1.485 4 4 0 0 1-.56-2.095q0-.48.131-1.04A4.4 4.4 0 0 1 2.04 10.71a4.07 4.07 0 0 1 .017-3.4 4.2 4.2 0 0 1 1.056-1.418 3.8 3.8 0 0 1 1.6-.842 3.9 3.9 0 0 1 .76-1.683q.593-.759 1.451-1.188a4.04 4.04 0 0 1 1.832-.429q.825 0 1.567.313.742.314 1.32.875a4 4 0 0 1 1.304-.215q1.106 0 2.046.545a4.14 4.14 0 0 1 1.501 1.485q.578.941.578 2.095 0 .48-.132 1.04.66.61 1.023 1.419.363.792.363 1.666 0 .892-.38 1.717a4.3 4.3 0 0 1-1.072 1.435 3.8 3.8 0 0 1-1.584.825 3.8 3.8 0 0 1-.775 1.683 4.06 4.06 0 0 1-1.436 1.188 4.04 4.04 0 0 1-1.832.429m-4.076-2.062q.825 0 1.435-.347l3.103-1.782a.36.36 0 0 0 .164-.313v-1.42L7.881 14.62a.67.67 0 0 1-.726 0l-3.118-1.798a.5.5 0 0 1-.017.115v.198q0 .841.396 1.551.413.693 1.139 1.089a3.2 3.2 0 0 0 1.617.412m.165-2.69a.4.4 0 0 0 .181.05q.083 0 .165-.05l1.238-.71-3.977-2.31a.7.7 0 0 1-.363-.643v-3.58q-.825.362-1.32 1.122a2.9 2.9 0 0 0-.495 1.65q0 .809.413 1.55.412.743 1.072 1.123zm3.91 3.663q.875 0 1.585-.396a2.96 2.96 0 0 0 1.534-2.64v-3.564a.32.32 0 0 0-.165-.297l-1.254-.726v4.604a.7.7 0 0 1-.363.643l-3.119 1.799a3 3 0 0 0 1.783.577m.627-6.039V8.878L10.01 7.822 8.129 8.878v2.244l1.881 1.056zM7.057 5.859a.7.7 0 0 1 .363-.644l3.119-1.798a3 3 0 0 0-1.782-.578q-.874 0-1.584.396A2.96 2.96 0 0 0 6.05 4.324a3.07 3.07 0 0 0-.396 1.551v3.547q0 .199.165.314l1.237.726zm8.383 7.887q.825-.364 1.303-1.123.495-.758.495-1.65a3.15 3.15 0 0 0-.412-1.55q-.413-.743-1.073-1.123l-3.086-1.782q-.099-.065-.181-.049a.3.3 0 0 0-.165.05l-1.238.692 3.993 2.327a.6.6 0 0 1 .264.264.64.64 0 0 1 .1.363zm-3.317-8.382a.63.63 0 0 1 .726 0l3.135 1.831v-.297q0-.792-.396-1.501a2.86 2.86 0 0 0-1.105-1.155q-.71-.43-1.65-.43-.825 0-1.436.347L8.294 5.941a.36.36 0 0 0-.165.314v1.418z"
        ),
        "claude": GlyphSpec(
            viewBox: CGRect(x: 0.0, y: 0.0, width: 24.0, height: 24.0),
            path: "m4.7144 15.9555 4.7174-2.6471.079-.2307-.079-.1275h-.2307l-.7893-.0486-2.6956-.0729-2.3375-.0971-2.2646-.1214-.5707-.1215-.5343-.7042.0546-.3522.4797-.3218.686.0608 1.5179.1032 2.2767.1578 1.6514.0972 2.4468.255h.3886l.0546-.1579-.1336-.0971-.1032-.0972L6.973 9.8356l-2.55-1.6879-1.3356-.9714-.7225-.4918-.3643-.4614-.1578-1.0078.6557-.7225.8803.0607.2246.0607.8925.686 1.9064 1.4754 2.4893 1.8336.3643.3035.1457-.1032.0182-.0728-.164-.2733-1.3539-2.4467-1.445-2.4893-.6435-1.032-.17-.6194c-.0607-.255-.1032-.4674-.1032-.7285L6.287.1335 6.6997 0l.9957.1336.419.3642.6192 1.4147 1.0018 2.2282 1.5543 3.0296.4553.8985.2429.8318.091.255h.1579v-.1457l.1275-1.706.2368-2.0947.2307-2.6957.0789-.7589.3764-.9107.7468-.4918.5828.2793.4797.686-.0668.4433-.2853 1.8517-.5586 2.9021-.3643 1.9429h.2125l.2429-.2429.9835-1.3053 1.6514-2.0643.7286-.8196.85-.9046.5464-.4311h1.0321l.759 1.1293-.34 1.1657-1.0625 1.3478-.8804 1.1414-1.2628 1.7-.7893 1.36.0729.1093.1882-.0183 2.8535-.607 1.5421-.2794 1.8396-.3157.8318.3886.091.3946-.3278.8075-1.967.4857-2.3072.4614-3.4364.8136-.0425.0304.0486.0607 1.5482.1457.6618.0364h1.621l3.0175.2247.7892.522.4736.6376-.079.4857-1.2142.6193-1.6393-.3886-3.825-.9107-1.3113-.3279h-.1822v.1093l1.0929 1.0686 2.0035 1.8092 2.5075 2.3314.1275.5768-.3218.4554-.34-.0486-2.2039-1.6575-.85-.7468-1.9246-1.621h-.1275v.17l.4432.6496 2.3436 3.5214.1214 1.0807-.17.3521-.6071.2125-.6679-.1214-1.3721-1.9246L14.38 17.959l-1.1414-1.9428-.1397.079-.674 7.2552-.3156.3703-.7286.2793-.6071-.4614-.3218-.7468.3218-1.4753.3886-1.9246.3157-1.53.2853-1.9004.17-.6314-.0121-.0425-.1397.0182-1.4328 1.9672-2.1796 2.9446-1.7243 1.8456-.4128.164-.7164-.3704.0667-.6618.4008-.5889 2.386-3.0357 1.4389-1.882.929-1.0868-.0062-.1579h-.0546l-6.3385 4.1164-1.1293.1457-.4857-.4554.0608-.7467.2307-.2429 1.9064-1.3114Z"
        ),
        "omp": GlyphSpec(
            viewBox: CGRect(x: 0.0, y: 0.0, width: 64.0, height: 64.0),
            path: "M14 16h36v8H40v32h-8V24h-6v22h-8V24h-4z"
        ),
        "grok": GlyphSpec(
            viewBox: CGRect(x: 56.0, y: 56.0, width: 400.0, height: 400.0),
            path: "M210.484 312.759L343.465 210.383C349.984 205.364 359.302 207.322 362.408 215.117C378.758 256.231 371.454 305.64 338.925 339.563C306.397 373.487 261.137 380.927 219.768 363.983L174.577 385.803C239.394 432.008 318.104 420.581 367.289 369.251C406.303 328.564 418.386 273.104 407.088 223.091L407.19 223.198C390.807 149.726 411.218 120.359 453.03 60.3072C454.02 58.8833 455.01 57.4595 456 56L400.978 113.382V113.204L210.45 312.794 M183.042 337.641C136.519 291.294 144.54 219.567 184.236 178.203C213.59 147.59 261.683 135.096 303.666 153.464L348.755 131.75C340.632 125.627 330.221 119.042 318.275 114.414C264.277 91.2407 199.63 102.774 155.735 148.516C113.513 192.549 100.236 260.254 123.036 318.027C140.069 361.206 112.148 391.748 84.0229 422.575C74.0561 433.503 64.0553 444.431 56 456L183.007 337.677"
        ),
        "kimi": GlyphSpec(
            viewBox: CGRect(x: -0.5, y: 0.0, width: 25.0, height: 25.0),
            path: "M21.7202 0.939941C22.9502 0.939941 23.9502 1.93994 23.9502 3.16994C23.9502 4.39994 22.9502 5.39994 21.7202 5.39994H19.7502C19.6002 5.39994 19.4902 5.27994 19.4902 5.13994V3.16994C19.4902 1.93994 20.4902 0.939941 21.7202 0.939941Z M9.39 13.9501L17.82 5.59012C17.98 5.43012 17.89 5.12012 17.68 5.12012H13.14C13.14 5.12012 13.04 5.14012 13 5.18012L3.92 14.1901C3.78 14.3301 3.57 14.2101 3.57 13.9801V5.39012C3.57 5.24012 3.47 5.12012 3.35 5.12012H0.219999C0.0999993 5.12012 0 5.24012 0 5.39012V23.9201C0 24.0701 0.0999993 24.1901 0.219999 24.1901H3.35C3.47 24.1901 3.57 24.0701 3.57 23.9201V20.1401C3.57 20.0601 3.6 19.9801 3.65 19.9301L6.47 17.1401C6.54 17.0701 6.63 17.0601 6.71 17.1101L14.24 22.6501C15.47 23.4801 16.85 23.9901 18.25 24.1401C18.37 24.1501 18.48 24.0301 18.48 23.8701V20.3101C18.48 20.1701 18.4 20.0601 18.29 20.0501C17.47 19.9201 16.66 19.6001 15.94 19.1101L9.42 14.3901C9.28 14.3001 9.27 14.0701 9.39 13.9501Z"
        ),
        "opencode": GlyphSpec(
            viewBox: CGRect(x: -30.0, y: 0.0, width: 300.0, height: 300.0),
            path: "M180 240H60V120H180V240Z M180 60H60V240H180V60ZM240 300H0V0H240V300Z"
        ),
        "agy": GlyphSpec(
            viewBox: CGRect(x: 0.0, y: 0.0, width: 100.0, height: 100.0),
            path: "M85.2843 88.0301C90.1329 91.6664 97.4057 89.2422 90.7389 82.5755C70.7389 63.1816 74.9813 9.84827 50.1329 9.84827C25.2843 9.84827 29.5267 63.1816 9.52673 82.5755C2.25402 89.8483 10.1328 91.6664 14.9813 88.0301C33.7692 75.3028 32.5571 52.8786 50.1329 52.8786C67.7086 52.8786 66.4965 75.3028 85.2843 88.0301Z"
        ),
    ]

    private var normalizedHarness: String {
        harness.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    var body: some View {
        let key = normalizedHarness
        Group {
            if let spec = Self.glyphs[key] {
                SVGPathShape(pathData: spec.path, viewBox: spec.viewBox)
                    .fill(tint, style: FillStyle(eoFill: true))
            } else if key == "shell" || key == "zsh" || key == "bash" || key == "fish" || key == "terminal" || key.isEmpty {
                ShellPromptMarkShape()
                    .stroke(
                        tint,
                        style: StrokeStyle(
                            lineWidth: max(1.35, size * 0.125),
                            lineCap: .round,
                            lineJoin: .round
                        )
                    )
            } else {
                Text(String(key.prefix(2)).uppercased())
                    .font(.system(size: max(8, size * 0.56), weight: .bold, design: .monospaced))
                    .foregroundStyle(tint)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(key.isEmpty ? "shell" : key)
    }
}
