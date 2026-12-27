import SwiftUI

/// A still, 680 × 224 landscape. Only the sun keeps its physical aspect ratio.
struct AppearancePreviewBackdrop: View {
    var body: some View {
        Canvas(opaque: true) { context, size in
            guard size.width > 0, size.height > 0 else { return }
            let sx = size.width / 680, sy = size.height / 224
            context.scaleBy(x: sx, y: sy)
            drawSky(in: &context, sx: sx, sy: sy)
            drawMountainsAndLake(in: &context)
            drawShore(in: &context, treeWidth: min(1, sy / sx * 1.2))
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func drawSky(in context: inout GraphicsContext, sx: CGFloat, sy: CGFloat) {
        let sky = Gradient(stops: [
            .init(color: rgb(0x706E9D), location: 0),
            .init(color: rgb(0xCD98A1), location: 0.39),
            .init(color: rgb(0xFFB079), location: 0.69),
            .init(color: rgb(0xFFD896), location: 1)
        ])
        context.fill(Path(CGRect(x: 0, y: 0, width: 680, height: 224)),
                     with: .linearGradient(sky, startPoint: .zero, endPoint: CGPoint(x: 0, y: 144)))

        let sun = CGPoint(x: 134, y: 92)
        var halo = context
        halo.translateBy(x: sun.x, y: sun.y)
        halo.scaleBy(x: 1.37, y: 1)
        let glow = Gradient(stops: [
            .init(color: rgb(0xFFFABE), location: 0),
            .init(color: rgb(0xFFBF63).opacity(0.58), location: 0.35),
            .init(color: rgb(0xFFB765).opacity(0), location: 1)
        ])
        halo.fill(Path(CGRect(x: -142, y: -142, width: 284, height: 284)),
                  with: .radialGradient(glow, center: .zero, startRadius: 0, endRadius: 142))

        let cloud = GraphicsContext.Shading.color(rgb(0xFFE5C5).opacity(0.32))
        context.fill(shape([(0,30),(261,50),(0,34)]), with: cloud)
        context.fill(shape([(0,48),(106,55),(185,69),(0,54)]), with: cloud)
        context.fill(shape([(194,76),(348,80),(408,85),(344,82)]), with: cloud)
        context.fill(shape([(680,17),(392,62),(544,45)]), with: cloud)
        let radius = min(20, 19 * sx, 23 * sy)
        let disk = CGRect(x: sun.x - radius / sx, y: sun.y - radius / sy,
                          width: 2 * radius / sx, height: 2 * radius / sy)
        context.fill(Path(ellipseIn: disk), with: .color(rgb(0xFFF6CF)))

        var birds = Path()
        birds.move(to: .zero)
        birds.addQuadCurve(to: CGPoint(x: 8, y: 4), control: CGPoint(x: 5, y: 0))
        birds.addQuadCurve(to: CGPoint(x: 15, y: -2), control: CGPoint(x: 9, y: -1))
        for (x, y, scale): (CGFloat, CGFloat, CGFloat) in [(215,43,1),(193,57,0.74),(233,32,0.8)] {
            let transform = CGAffineTransform(translationX: x, y: y).scaledBy(x: scale, y: scale)
            context.stroke(birds.applying(transform), with: .color(rgb(0x55405A).opacity(0.83)), lineWidth: 1.4)
        }
    }

    private func drawMountainsAndLake(in context: inout GraphicsContext) {
        context.fill(shape([
            (0,84),(60,106),(89,98),(123,109),(161,108),(178,103),(206,107),(248,86),(296,106),
            (324,102),(352,112),(422,81),(454,92),(507,63),(548,91),(582,89),(618,93),(680,64),(680,140),(0,140)
        ]), with: .color(rgb(0xB77A82)))
        context.fill(shape([
            (0,99),(85,118),(135,114),(166,118),(197,111),(251,119),(274,111),(304,116),(334,110),
            (374,91),(388,94),(421,83),(459,95),(495,84),(558,75),(603,61),(639,45),(680,32),(680,140),(0,140)
        ]), with: .color(rgb(0x97677E)))
        context.fill(shape([
            (0,88),(40,106),(91,123),(137,128),(164,134),(210,135),(233,125),(256,123),(289,111),(310,107),
            (340,112),(361,115),(412,94),(445,85),(468,88),(510,80),(538,68),(582,58),(626,65),(680,51),(680,140),(0,140)
        ]), with: .color(rgb(0x70597A)))
        context.fill(shape([
            (680,53),(661,61),(604,70),(552,96),(523,94),(505,102),(452,113),(429,119),
            (380,111),(343,121),(330,127),(283,128),(247,134),(219,141),(680,141)
        ]), with: .color(rgb(0x534D70)))

        let lake = Gradient(colors: [rgb(0xFDB689), rgb(0xBB8599), rgb(0x636184)])
        context.fill(Path(CGRect(x: 0, y: 135, width: 680, height: 89)),
                     with: .linearGradient(lake, startPoint: CGPoint(x: 120, y: 135), endPoint: CGPoint(x: 134, y: 224)))
        context.fill(shape([(0,108),(22,115),(57,119),(78,125),(99,129),(125,139),(0,139)]), with: .color(rgb(0x675677)))

        func ripples(_ lines: [(CGFloat, CGFloat, CGFloat)]) -> Path {
            Path { path in
                for (x, y, length) in lines {
                    path.move(to: CGPoint(x: x, y: y))
                    path.addLine(to: CGPoint(x: x + length, y: y))
                }
            }
        }
        let reflection = ripples([(116,136,34),(126,138,19),(113,141,44),(119,144,21),(133,148,13),(117,152,30),
                                  (132,155,14),(104,159,35),(117,165,28),(133,171,16),(117,177,22),(111,185,47)])
        let water = ripples([(52,143,34),(178,138,28),(155,148,29),(38,150,67),(85,154,22),(169,162,88),
                             (76,174,42),(99,183,34),(161,194,87),(78,191,75),(196,208,36),(157,204,48),(418,155,160)])
        context.stroke(reflection, with: .color(rgb(0xFFE6AB).opacity(0.9)), lineWidth: 1.2)
        context.stroke(water, with: .color(rgb(0xFFDBBC).opacity(0.65)), lineWidth: 0.8)
    }

    private func drawShore(in context: inout GraphicsContext, treeWidth: CGFloat) {
        context.fill(shape([(680,78),(647,76),(600,90),(569,99),(546,109),(528,107),(441,138),(393,145),(365,152),(680,152)]),
                     with: .color(rgb(0x494966)))
        let ridge = shape([(680,82),(644,98),(623,117),(578,124),(521,138),(497,151),(466,163),
                           (404,168),(357,186),(298,198),(266,215),(207,224),(680,224)])
        context.fill(ridge, with: .linearGradient(Gradient(colors: [rgb(0x464B69), rgb(0x18263D)]),
                                                 startPoint: CGPoint(x: 0, y: 82), endPoint: CGPoint(x: 0, y: 224)))
        context.fill(shape([(0,126),(28,134),(48,147),(82,158),(0,163)]), with: .color(rgb(0x393D59)))

        // Keep both banks and the pine silhouettes wound in the same direction.
        var forest = shape([(0,224),(183,224),(138,203),(107,196),(65,187),(32,161),(0,151)])
        forest.addPath(shape([(680,139),(651,145),(624,157),(585,166),(515,200),(446,224),(680,224)]))
        let pine = shape([(0,0),(-2,10),(-0.7,9.8),(-4,16),(-1.5,15),(-5,22),(-2,21),(-6,29),(-1,28),
                          (-1,33),(1,33),(1,29),(6,30),(2,21),(5,22),(1.4,15),(3.8,16),(0.9,10),(2.2,10)])
        // Fixed spacing and height variations keep the skyline still while resizing.
        for index in 0..<104 {
            let edge = CGFloat(index * 37 % 103) / 103
            let left = index.isMultiple(of: 2)
            let x = left ? edge * 116 : 680 - edge * 212
            let y = left ? 157 + edge * 57 : 140 + edge * 80
            let scale = (0.18 + CGFloat(index * 79 % 61) / 51) * (1.17 - edge * 0.79)
            let position = CGAffineTransform(translationX: x, y: y - 30 * scale)
            forest.addPath(pine, transform: position.scaledBy(x: scale * treeWidth, y: scale))
        }
        context.fill(forest, with: .color(rgb(0x242D46)))
        let foreground = GraphicsContext.Shading.color(rgb(0x162437))
        context.fill(shape([(0,186),(13,195),(33,196),(88,224),(0,224)]), with: foreground)
        context.fill(shape([(680,163),(623,200),(565,224),(680,224)]), with: foreground)
    }

    private func shape(_ vertices: [(CGFloat, CGFloat)]) -> Path {
        Path { path in
            path.addLines(vertices.map { CGPoint(x: $0.0, y: $0.1) })
            path.closeSubpath()
        }
    }

    private func rgb(_ value: Int) -> Color {
        Color(red: Double(value >> 16) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
    }
}
